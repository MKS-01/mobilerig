import Darwin
import Foundation

/// What a program that holds a port is, as far as mobile work goes.
public enum Tool: Sendable, Equatable {
    case metro, expo, flutter, gradle, kotlin, adb, emulator
    /// Anything else, by its program's name.
    case other(String)

    public var name: String {
        switch self {
        case .metro: "Metro"
        case .expo: "Expo"
        case .flutter: "Flutter"
        case .gradle: "Gradle"
        case .kotlin: "Kotlin compiler"
        case .adb: "adb"
        case .emulator: "Android emulator"
        case .other(let name): name
        }
    }

    public var isKnown: Bool { if case .other = self { false } else { true } }
    /// They pick a free port each time, so its number says nothing.
    public var hasFixedPort: Bool { self != .gradle && self != .kotlin }

    static func of(program: String, arguments: [String]) -> Tool {
        let name = (program as NSString).lastPathComponent
        if name == "adb" { return .adb }
        if name.hasPrefix("qemu-system") { return .emulator }
        if arguments.contains(where: { $0.hasPrefix("org.gradle.launcher.daemon") }) { return .gradle }
        if arguments.contains(where: { $0.hasPrefix("org.jetbrains.kotlin.daemon") }) { return .kotlin }
        // Whole parts of paths: a project may have any of these words in its own name.
        let parts = Set(arguments.dropFirst().flatMap { $0.split(separator: "/") }.map(String.init))
        if name.hasPrefix("dart"), arguments.contains(where: { $0.contains("flutter_tools") }) { return .flutter }
        if ["node", "bun"].contains(name) {
            if parts.contains("expo"), !parts.isDisjoint(with: ["start", "run:ios", "run:android"]) { return .expo }
            if parts.contains("metro") || (parts.contains("react-native") && parts.contains("start")) { return .metro }
        }
        return .other(name)
    }
}

/// A program of this user's that waits for connections, with all its ports.
public struct Listener: Sendable, Identifiable, Equatable {
    public let pid: pid_t
    /// With the pid it names one program: macOS gives a pid out again.
    public let started: Date
    public let ports: [Int]
    public let tool: Tool
    /// The project it works for, when its folder or its log says so.
    public let project: URL?
    public let memoryBytes: Int
    /// Part of macOS or of an app, which is not ours to stop.
    public let isApp: Bool

    public var id: pid_t { pid }
    /// What mobile work is about; the rest is only listed to say who holds a port.
    /// macOS hands out the ports from 49152 on: a server for people has a lower one.
    public var isDevTool: Bool { tool.isKnown || (project != nil && !isApp && ports.contains { $0 < 49152 }) }
}

public enum Listeners {
    /// All of them now, but this app's own. Other users' programs can't be read without root and are not there.
    @concurrent public static func now(home: URL = .homeDirectory) async -> [Listener] {
        let mine = getpid()
        return pids().compactMap { pid -> Listener? in
            guard pid != mine, let info = info(pid), info.pbi_ppid != UInt32(mine) else { return nil }
            return listener(pid, info, home: home)
        }
        .sorted { ($0.ports[0], $0.pid) < ($1.ports[0], $1.pid) }
    }

    /// Asks it to end, or with `force` ends it. False when it is still there a few seconds later.
    @concurrent public static func stop(_ listener: Listener, force: Bool = false) async -> Bool {
        func isThere() -> Bool { info(listener.pid).map(start) == listener.started }
        // Its pid may be another program's by now.
        guard isThere() else { return true }
        guard kill(listener.pid, force ? SIGKILL : SIGTERM) == 0 else { return errno == ESRCH }
        for _ in 0..<25 {
            if !isThere() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return !isThere()
    }

    static func listener(_ pid: pid_t, _ info: proc_bsdinfo, home: URL) -> Listener? {
        let ports = ports(of: pid)
        guard !ports.isEmpty, let (program, arguments) = command(of: pid) else { return nil }
        let tool = Tool.of(program: program, arguments: arguments)
        let folder: URL? = switch tool {
        case .gradle: gradleFolder(pid, home: home)
        // Shared: the folder they were started from means nothing.
        case .adb, .emulator, .kotlin: nil
        default: folder(of: pid)
        }
        // Homebrew's Python and a JDK live in such folders and still run people's own servers.
        let isRuntime = program.contains("/Python.app/") || program.hasPrefix("/Library/Java/")
        let isApp = !isRuntime && (program.contains(".app/") || ["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/"].contains { program.hasPrefix($0) })
        return Listener(
            pid: pid, started: start(info), ports: ports, tool: tool, project: folder.flatMap { project(of: $0, home: home) },
            memoryBytes: memory(of: pid), isApp: isApp && !tool.isKnown)
    }

    /// The nearest folder above that is a project. Only names are looked for, so macOS has nothing to ask about.
    static func project(of folder: URL, home: URL) -> URL? {
        let marks = ["package.json", "pubspec.yaml", "settings.gradle.kts", "settings.gradle", "Podfile", "Package.swift", ".git"]
        func isProject(_ folder: URL) -> Bool { marks.contains { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) } }
        let top = home.standardizedFileURL.path + "/"
        var folder = folder.standardizedFileURL
        while folder.path.hasPrefix(top) {
            let above = folder.deletingLastPathComponent()
            // The native half of an app is named after its platform, not after the app.
            if isProject(folder) { return ["android", "ios"].contains(folder.lastPathComponent) && isProject(above) ? above : folder }
            folder = above
        }
        return nil
    }

    /// A Gradle daemon runs in Gradle's own folder; its log says where the last build was.
    private static func gradleFolder(_ pid: pid_t, home: URL) -> URL? {
        let daemons = home.appending(path: ".gradle/daemon")
        for version in (try? FileManager.default.contentsOfDirectory(at: daemons, includingPropertiesForKeys: nil)) ?? [] {
            guard let log = try? FileHandle(forReadingFrom: version.appending(path: "daemon-\(pid).out.log")) else { continue }
            defer { try? log.close() }
            let size = (try? log.seekToEnd()) ?? 0, most: UInt64 = 4 * 1024 * 1024
            try? log.seek(toOffset: size > most ? size - most : 0)
            return lastBuild(in: String(decoding: (try? log.readToEnd()) ?? Data(), as: UTF8.self)).map { URL(filePath: $0) }
        }
        return nil
    }

    static func lastBuild(in log: String) -> String? {
        guard let mark = log.range(of: "currentDir=", options: .backwards) else { return nil }
        let rest = log[mark.upperBound...].prefix { $0 != "}" && $0 != "\n" }
        return rest.hasPrefix("/") ? String(rest) : nil
    }

    // MARK: Asking macOS

    private static func pids() -> [pid_t] {
        let room = Int(proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)) / MemoryLayout<pid_t>.size + 32
        var pids = [pid_t](repeating: 0, count: room)
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(room * MemoryLayout<pid_t>.size))
        return pids.prefix(max(0, Int(bytes)) / MemoryLayout<pid_t>.size).filter { $0 > 0 }
    }

    static func info(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    private static func start(_ info: proc_bsdinfo) -> Date {
        Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
    }

    private static func ports(of pid: pid_t) -> [Int] {
        let one = MemoryLayout<proc_fdinfo>.size
        let room = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)) / one + 16
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: room)
        let bytes = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(room * one)))
        guard bytes > 0 else { return [] }
        var ports: Set<Int> = []
        for file in files.prefix(bytes / one) where file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var socket = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &socket, size) == size,
                socket.psi.soi_kind == Int32(SOCKINFO_TCP), socket.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN)
            else { continue }
            ports.insert(Int(UInt16(truncatingIfNeeded: socket.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport).byteSwapped))
        }
        return ports.sorted()
    }

    /// Its program and arguments. Never shown or logged: arguments can hold secrets.
    private static func command(of pid: pid_t) -> (String, [String])? {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var rest = bytes[4..<size]
        func next() -> String {
            let text = rest.prefix { $0 != 0 }
            rest = rest.dropFirst(text.count + 1)
            return String(decoding: text, as: UTF8.self)
        }
        let program = next()
        rest = rest.drop { $0 == 0 }
        // Its environment comes after these and is left unread.
        return (program, (0..<max(0, count)).map { _ in next() })
    }

    private static func folder(of pid: pid_t) -> URL? {
        var paths = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &paths, size) == size else { return nil }
        let path = withUnsafeBytes(of: &paths.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : URL(filePath: path)
    }

    private static func memory(of pid: pid_t) -> Int {
        var usage = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return ok == 0 ? Int(usage.ri_phys_footprint) : 0
    }
}
