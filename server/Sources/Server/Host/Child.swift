// Child processes, with posix_spawn: each gets a group of its own and none of mobilerigd's sockets, so an
// emulator can outlive the server without holding its port.
import Darwin
import Foundation

/// What a command said and how it ended.
struct Output: Sendable {
    var code: Int32
    var out: Data
    var err: Data
    var ok: Bool { code == 0 }
    var text: String { String(decoding: out, as: UTF8.self) }
    var errorText: String { String(decoding: err, as: UTF8.self) }
}

final class Child: @unchecked Sendable {
    enum Pipe {
        case none, pipe, inherit
        /// stderr only: the same place as stdout.
        case toOutput
    }

    let pid: pid_t
    let input: FileHandle?
    let output: FileHandle?
    let errors: FileHandle?
    private let ended = DispatchGroup()
    private let lock = NSLock()
    private var status: Int32?

    /// `yields`: it and all it starts give way to the devices and their picture.
    init(
        _ argv: [String], env: [String: String]? = nil, cwd: String? = nil,
        input: Pipe = .none, output: Pipe = .none, errors: Pipe = .none, yields: Bool = false
    ) throws {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        var theirs: [Int32] = [], ours: [Int32] = []
        func wire(_ fd: Int32, _ how: Pipe) -> FileHandle? {
            switch how {
            case .none:
                posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0)
            case .inherit:
                posix_spawn_file_actions_addinherit_np(&actions, fd)
            case .toOutput:
                posix_spawn_file_actions_adddup2(&actions, 1, fd)
            case .pipe:
                var ends: [Int32] = [0, 0]
                guard Darwin.pipe(&ends) == 0 else { return nil }
                for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
                let (child, parent) = fd == 0 ? (ends[0], ends[1]) : (ends[1], ends[0])
                posix_spawn_file_actions_adddup2(&actions, child, fd)
                theirs.append(child)
                ours.append(parent)
                return FileHandle(fileDescriptor: parent, closeOnDealloc: true)
            }
            return nil
        }
        let stdin = wire(0, input), stdout = wire(1, output), stderr = wire(2, errors)
        if let cwd { posix_spawn_file_actions_addchdir_np(&actions, cwd) }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // mobilerigd ignores SIGPIPE and catches SIGTERM: a child must not inherit either.
        var defaults = sigset_t(), mask = sigset_t()
        sigemptyset(&defaults)
        for signal in [SIGPIPE, SIGTERM, SIGINT] { sigaddset(&defaults, signal) }
        sigemptyset(&mask)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &mask)
        posix_spawnattr_setpgroup(&attributes, 0)
        if yields { posix_spawnattr_set_qos_class_np(&attributes, QOS_CLASS_UTILITY) }
        posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        let arguments = argv.map { strdup($0) } + [nil]
        let environment = (env ?? ProcessInfo.processInfo.environment).map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            for pointer in arguments + environment { free(pointer) }
            for fd in theirs { close(fd) }
        }
        var started: pid_t = 0
        let failed = posix_spawn(&started, argv[0], &actions, &attributes, arguments, environment)
        guard failed == 0 else { throw POSIXError(POSIXErrorCode(rawValue: failed) ?? .EINVAL) }
        pid = started
        (self.input, self.output, self.errors) = (stdin, stdout, stderr)

        ended.enter()
        Thread.detachNewThread { [self] in
            var raw: Int32 = 0
            while waitpid(started, &raw, 0) < 0 && errno == EINTR {}
            let signal = raw & 0x7F
            lock.withLock { status = signal == 0 ? (raw >> 8) & 0xFF : 128 + signal }
            ended.leave()
        }
    }

    var exitCode: Int32? { lock.withLock { status } }

    /// Waits for the end; nil when `seconds` passed first.
    @discardableResult
    func wait(_ seconds: TimeInterval? = nil) -> Int32? {
        if let seconds { _ = ended.wait(timeout: .now() + seconds) } else { ended.wait() }
        return exitCode
    }

    func signal(_ signal: Int32) {
        if exitCode == nil { kill(pid, signal) }
    }

    /// Asks it to end, and kills it if it has not after 2 s. `simctl spawn` ends what it runs in a simulator only when asked:
    /// killed at once, it leaves that running.
    func stop() {
        signal(SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { self.signal(SIGKILL) }
    }

    /// The whole group. False once nothing is left in it.
    @discardableResult
    func signalGroup(_ signal: Int32) -> Bool { kill(-pid, signal) == 0 }

    func write(_ data: Data) throws {
        try input?.write(contentsOf: data)
    }

    func closeInput() {
        try? input?.close()
    }

    /// Reads the pipes until they close, running `tick` at least every 100 ms. After the child ends it
    /// waits only `linger` more: something it left running can hold a pipe open for ever.
    func pump(linger: TimeInterval = 1, got: (_ isError: Bool, _ bytes: Data) -> Void, tick: () -> Void = {}) {
        var open = [(output, false), (errors, true)].compactMap { handle, isError in handle.map { ($0.fileDescriptor, isError) } }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var deadline: Date?
        while !open.isEmpty {
            tick()
            if exitCode != nil, deadline == nil { deadline = Date() + linger }
            if let deadline, Date() > deadline { return }
            var polled = open.map { pollfd(fd: $0.0, events: Int16(POLLIN), revents: 0) }
            guard poll(&polled, nfds_t(polled.count), 100) > 0 else { continue }
            for one in polled where one.revents != 0 {
                let n = read(one.fd, &buffer, buffer.count)
                if n > 0 {
                    autoreleasepool { got(open.first { $0.0 == one.fd }?.1 ?? false, Data(buffer[0..<n])) }
                } else if n == 0 || errno != EINTR {
                    open.removeAll { $0.0 == one.fd }
                }
            }
        }
    }

    /// Calls `got` with each piece of stdout, on a thread of its own, until it closes; then `end`.
    func stream(_ got: @escaping (Data) -> Void, end: @escaping () -> Void = {}) {
        Thread.detachNewThread { [self] in
            // read(2), which returns what is there: FileHandle waits for the whole count.
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while let fd = output?.fileDescriptor {
                let n = Darwin.read(fd, &buffer, buffer.count)
                // A pool for each piece: this thread can run for days.
                if n > 0 { autoreleasepool { got(Data(buffer[0..<n])) } } else if n == 0 || errno != EINTR { break }
            }
            wait()
            end()
        }
    }

    /// Runs one tool without a shell and returns what it said. Killed after `timeout`.
    static func run(_ argv: [String], env: [String: String]? = nil, cwd: String? = nil, timeout: TimeInterval = 60, yields: Bool = false) -> Output {
        guard let child = try? Child(argv, env: env, cwd: cwd, output: .pipe, errors: .pipe, yields: yields) else {
            return Output(code: 127, out: Data(), err: Data("could not start".utf8))
        }
        var out = Data(), err = Data()
        let limit = Date() + timeout
        var killed = false
        child.pump { isError, bytes in
            if isError { err.append(bytes) } else { out.append(bytes) }
        } tick: {
            if !killed, Date() > limit, child.exitCode == nil {
                child.signalGroup(SIGKILL)
                killed = true
            }
        }
        if child.wait(max(0.1, limit.timeIntervalSinceNow)) == nil { child.signalGroup(SIGKILL) }
        return Output(code: child.wait() ?? 1, out: out, err: err)
    }
}

/// Text that arrives in pieces, handed on one line at a time.
struct Lines {
    private var pending = Data()
    /// A line with no end is cut here rather than grown without limit.
    var longest = 64 * 1024

    mutating func push(_ bytes: Data, line: (String) -> Void) {
        pending.append(bytes)
        var start = pending.startIndex
        while let end = pending[start...].firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            line(String(decoding: pending[start..<end], as: UTF8.self))
            var next = pending.index(after: end)
            if pending[end] == 0x0D, next < pending.endIndex, pending[next] == 0x0A { next = pending.index(after: next) }
            start = next
        }
        pending = Data(pending[start...])
        if pending.count > longest { flush(line: line) }
    }

    mutating func flush(line: (String) -> Void) {
        if !pending.isEmpty { line(String(decoding: pending, as: UTF8.self)) }
        pending = Data()
    }
}
