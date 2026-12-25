// launchd appends mobilerigd's output to one file and never trims it.
import Darwin
import Foundation

/// Keeps the end of the file `fd` writes to once it has grown past `limit`. Anything but a file is left alone.
public func trimLog(_ fd: Int32, over limit: Int = 5 << 20, keeping: Int = 1 << 20) {
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return }
    // So that what is written next goes to the new end, not to where the file used to end.
    let flags = fcntl(fd, F_GETFL)
    guard flags >= 0, fcntl(fd, F_SETFL, flags | O_APPEND) == 0, info.st_size > limit else { return }
    var name = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    guard fcntl(fd, F_GETPATH, &name) == 0, let file = FileHandle(forReadingAtPath: String(cString: name)) else { return }
    defer { try? file.close() }
    guard (try? file.seek(toOffset: UInt64(Int(info.st_size) - keeping))) != nil, let end = try? file.readToEnd() else { return }
    // The first line kept may be cut in half.
    let whole = end.firstIndex(of: 0x0A).map { end[end.index(after: $0)...] } ?? end[...]
    guard ftruncate(fd, 0) == 0 else { return }
    _ = Data(whole).withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
}
