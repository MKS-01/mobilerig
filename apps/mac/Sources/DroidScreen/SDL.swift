import Darwin

// The part of SDL 2 that Google's `apksim` draws through, without a window: `apksim` loads this in SDL's place
// (DROIDSIM_SDL2_LIB). Each picture goes into memory it shares with MobileRig, and touches and keys come back over a
// socket. It runs in the process of the app under test, so MobileRig trusts nothing it says (`DroidPictures`).
// The names, numbers and layouts are SDL's.

/// Memory for three pictures, so that one can be read while the next is written.
private let slots = 3
private nonisolated(unsafe) var memory: UnsafeMutableRawPointer?
private nonisolated(unsafe) var slotBytes = 0
private nonisolated(unsafe) var next = 0
private nonisolated(unsafe) var link: Int32 = -1
private nonisolated(unsafe) var size: (w: Int32, h: Int32) = (0, 0)
private nonisolated(unsafe) var texture: (w: Int32, h: Int32) = (0, 0)
private nonisolated(unsafe) var isOpen = false
/// Any address will do for SDL's window, renderer and texture: there is one of each.
private nonisolated(unsafe) let handle = UnsafeMutableRawPointer.allocate(byteCount: 16, alignment: 16)

private func setting(_ name: String) -> String? { getenv(name).map { String(cString: $0) } }

// MARK: The link

private func open() -> Bool {
    if isOpen { return true }
    guard let name = setting("MOBILERIG_SCREEN_MEMORY"), let path = setting("MOBILERIG_SCREEN_SOCKET") else { return false }
    var address = sockaddr_un()
    guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
    let file = mobilerig_shm_open(name, O_RDWR)
    var info = stat()
    guard file >= 0, fstat(file, &info) == 0, info.st_size > 0,
        let map = mmap(nil, Int(info.st_size), PROT_READ | PROT_WRITE, MAP_SHARED, file, 0), map != MAP_FAILED
    else { return false }
    close(file)
    link = socket(AF_UNIX, SOCK_STREAM, 0)
    let joined = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(link, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard joined == 0 else { return false }
    var on: Int32 = 1
    setsockopt(link, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
    (memory, slotBytes, isOpen) = (map, Int(info.st_size) / slots, true)
    var thread: pthread_t?
    pthread_create(&thread, nil, { _ in listen(); return nil }, nil)
    return true
}

/// `shm_open` takes a variable number of arguments, which Swift can't call by its name.
private func mobilerig_shm_open(_ name: String, _ flags: Int32) -> Int32 {
    typealias Open = @convention(c) (UnsafePointer<CChar>, Int32) -> Int32
    guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "shm_open") else { return -1 }
    return unsafeBitCast(found, to: Open.self)(name, flags)
}

/// Each message is 48 bytes: what, three numbers, 32 bytes of text.
private func listen() {
    var bytes = [UInt8](repeating: 0, count: 48)
    while true {
        var got = 0
        while got < 48 {
            let n = bytes.withUnsafeMutableBytes { read(link, $0.baseAddress! + got, 48 - got) }
            if n < 0, errno == EINTR { continue }
            // MobileRig is gone: an app nobody can see must not go on.
            if n <= 0 { _exit(0) }
            got += n
        }
        bytes.withUnsafeBytes { take($0) }
    }
}

private func take(_ message: UnsafeRawBufferPointer) {
    func number(_ at: Int) -> Int32 { message.loadUnaligned(fromByteOffset: at * 4, as: Int32.self) }
    let (a, b, c) = (number(1), number(2), number(3))
    switch number(0) {
    // Touch down, move and up, as the left button.
    case 1: push(0x401) { $0[4] = 0x0101_01; $0[5] = a; $0[6] = b }
    case 2: push(0x400) { $0[4] = 1; $0[5] = a; $0[6] = b }
    case 3: push(0x402) { $0[4] = 0x0100_01; $0[5] = a; $0[6] = b }
    // A key: its symbol, scancode and modifiers.
    case 4, 5:
        let isDown = number(0) == 4
        push(isDown ? 0x300 : 0x301) { $0[3] = isDown ? 1 : 0; $0[4] = b; $0[5] = a; $0[6] = c }
    case 6:
        push(0x303) { event in
            UnsafeMutableRawPointer(event + 3).copyMemory(from: message.baseAddress! + 16, byteCount: 31)
        }
    default: break
    }
}

// MARK: Events

private nonisolated(unsafe) let lock: UnsafeMutablePointer<pthread_mutex_t> = {
    let made = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)
    pthread_mutex_init(made, nil)
    return made
}()
private nonisolated(unsafe) let arrived: UnsafeMutablePointer<pthread_cond_t> = {
    let made = UnsafeMutablePointer<pthread_cond_t>.allocate(capacity: 1)
    pthread_cond_init(made, nil)
    return made
}()
private let eventBytes = 56, most = 512
private nonisolated(unsafe) let queue = UnsafeMutableRawPointer.allocate(byteCount: eventBytes * most, alignment: 8)
private nonisolated(unsafe) var first = 0
private nonisolated(unsafe) var count = 0
private nonisolated(unsafe) var registered: UInt32 = 0x8000

private func push(_ kind: Int32, _ fill: (UnsafeMutablePointer<Int32>) -> Void) {
    withUnsafeTemporaryAllocation(byteCount: eventBytes, alignment: 8) { event in
        memset(event.baseAddress!, 0, eventBytes)
        let fields = event.baseAddress!.assumingMemoryBound(to: Int32.self)
        fields[0] = kind
        fields[1] = Int32(truncatingIfNeeded: clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000_000)
        fields[2] = 1
        fill(fields)
        _ = SDL_PushEvent(event.baseAddress!)
    }
}

/// With the lock held.
private func pop(_ into: UnsafeMutableRawPointer?) {
    guard let into else { return }
    memcpy(into, queue + first * eventBytes, eventBytes)
    (first, count) = ((first + 1) % most, count - 1)
}

@_cdecl("SDL_PushEvent") public func SDL_PushEvent(_ event: UnsafeRawPointer) -> Int32 {
    pthread_mutex_lock(lock)
    defer { pthread_mutex_unlock(lock) }
    guard count < most else { return 0 }
    memcpy(queue + (first + count) % most * eventBytes, event, eventBytes)
    count += 1
    pthread_cond_signal(arrived)
    return 1
}

@_cdecl("SDL_PollEvent") public func SDL_PollEvent(_ event: UnsafeMutableRawPointer?) -> Int32 {
    pthread_mutex_lock(lock)
    defer { pthread_mutex_unlock(lock) }
    guard count > 0 else { return 0 }
    pop(event)
    return 1
}

@_cdecl("SDL_WaitEvent") public func SDL_WaitEvent(_ event: UnsafeMutableRawPointer?) -> Int32 {
    pthread_mutex_lock(lock)
    defer { pthread_mutex_unlock(lock) }
    while count == 0 { pthread_cond_wait(arrived, lock) }
    pop(event)
    return 1
}

@_cdecl("SDL_RegisterEvents") public func SDL_RegisterEvents(_ count: Int32) -> UInt32 {
    defer { registered += UInt32(count) }
    return registered
}

@_cdecl("SDL_EventState") public func SDL_EventState(_ kind: UInt32, _ state: Int32) -> UInt8 { 1 }
@_cdecl("SDL_GetModState") public func SDL_GetModState() -> Int32 { 0 }

// MARK: The picture

@_cdecl("SDL_CreateTexture") public func SDL_CreateTexture(_ renderer: UnsafeRawPointer?, _ format: UInt32, _ access: Int32, _ w: Int32, _ h: Int32) -> UnsafeMutableRawPointer? {
    texture = (w, h)
    // ARGB8888, which is BGRA in memory. Another one would show wrong colours.
    return format == 0x1636_2004 ? handle : nil
}

@_cdecl("SDL_UpdateTexture") public func SDL_UpdateTexture(_ texture_: UnsafeRawPointer?, _ part: UnsafeRawPointer?, _ pixels: UnsafeRawPointer, _ pitch: Int32) -> Int32 {
    let (w, h) = (Int(texture.w), Int(texture.h))
    guard part == nil, let memory, w > 0, h > 0, w * h * 4 <= slotBytes else { return -1 }
    let to = memory + next * slotBytes
    if Int(pitch) == w * 4 {
        memcpy(to, pixels, w * h * 4)
    } else {
        for row in 0..<h { memcpy(to + row * w * 4, pixels + row * Int(pitch), w * 4) }
    }
    var said: (Int32, Int32, Int32, Int32) = (1, Int32(next), texture.w, texture.h)
    // Never waits for MobileRig: when it is behind, it wants the newest picture only.
    send(link, &said, 16, MSG_DONTWAIT)
    next = (next + 1) % slots
    return 0
}

@_cdecl("SDL_DestroyTexture") public func SDL_DestroyTexture(_ texture: UnsafeRawPointer?) {}
@_cdecl("SDL_RenderClear") public func SDL_RenderClear(_ renderer: UnsafeRawPointer?) -> Int32 { 0 }
@_cdecl("SDL_RenderCopy") public func SDL_RenderCopy(_ renderer: UnsafeRawPointer?, _ texture: UnsafeRawPointer?, _ from: UnsafeRawPointer?, _ to: UnsafeRawPointer?) -> Int32 { 0 }
@_cdecl("SDL_RenderPresent") public func SDL_RenderPresent(_ renderer: UnsafeRawPointer?) {}
@_cdecl("SDL_RenderSetLogicalSize") public func SDL_RenderSetLogicalSize(_ renderer: UnsafeRawPointer?, _ w: Int32, _ h: Int32) -> Int32 { 0 }
@_cdecl("SDL_SetRenderDrawColor") public func SDL_SetRenderDrawColor(_ renderer: UnsafeRawPointer?, _ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> Int32 { 0 }

// MARK: The window there isn't

private let ownName = StaticString("mobilerig")
private func text(_ of: StaticString) -> UnsafePointer<CChar> { UnsafeRawPointer(of.utf8Start).assumingMemoryBound(to: CChar.self) }

@_cdecl("SDL_Init") public func SDL_Init(_ flags: UInt32) -> Int32 { open() ? 0 : -1 }
@_cdecl("SDL_GetError") public func SDL_GetError() -> UnsafePointer<CChar> { text("MobileRig's screen could not be reached") }
@_cdecl("SDL_SetHint") public func SDL_SetHint(_ name: UnsafePointer<CChar>?, _ value: UnsafePointer<CChar>?) -> Int32 { 1 }
@_cdecl("SDL_GetCurrentVideoDriver") public func SDL_GetCurrentVideoDriver() -> UnsafePointer<CChar> { text(ownName) }

@_cdecl("SDL_CreateWindow") public func SDL_CreateWindow(_ title: UnsafePointer<CChar>?, _ x: Int32, _ y: Int32, _ w: Int32, _ h: Int32, _ flags: UInt32) -> UnsafeMutableRawPointer? {
    size = (w, h)
    return handle
}

@_cdecl("SDL_CreateRenderer") public func SDL_CreateRenderer(_ window: UnsafeRawPointer?, _ index: Int32, _ flags: UInt32) -> UnsafeMutableRawPointer? { handle }

/// SDL_RendererInfo: a name, flags, formats and the largest texture.
@_cdecl("SDL_GetRendererInfo") public func SDL_GetRendererInfo(_ renderer: UnsafeRawPointer?, _ info: UnsafeMutableRawPointer) -> Int32 {
    memset(info, 0, 88)
    info.storeBytes(of: text(ownName), as: UnsafePointer<CChar>.self)
    info.storeBytes(of: 2, toByteOffset: 8, as: UInt32.self) // accelerated, with no vsync of its own
    for at in [80, 84] { info.storeBytes(of: 16384, toByteOffset: at, as: Int32.self) }
    return 0
}

@_cdecl("SDL_GetRendererOutputSize") public func SDL_GetRendererOutputSize(_ renderer: UnsafeRawPointer?, _ w: UnsafeMutablePointer<Int32>, _ h: UnsafeMutablePointer<Int32>) -> Int32 {
    (w.pointee, h.pointee) = size
    return 0
}

/// SDL_DisplayMode. Large, so that the picture keeps the device's own size.
@_cdecl("SDL_GetDesktopDisplayMode") public func SDL_GetDesktopDisplayMode(_ display: Int32, _ mode: UnsafeMutablePointer<Int32>) -> Int32 {
    memset(mode, 0, 24)
    (mode[0], mode[1], mode[2]) = (0x1636_2004, 8192, 8192)
    mode[3] = setting("MOBILERIG_SCREEN_HZ").flatMap { Int32($0) } ?? 60
    return 0
}

@_cdecl("SDL_GetDisplayUsableBounds") public func SDL_GetDisplayUsableBounds(_ display: Int32, _ bounds: UnsafeMutablePointer<Int32>) -> Int32 {
    (bounds[0], bounds[1], bounds[2], bounds[3]) = (0, 0, 8192, 8192)
    return 0
}

@_cdecl("SDL_GetWindowDisplayIndex") public func SDL_GetWindowDisplayIndex(_ window: UnsafeRawPointer?) -> Int32 { 0 }
@_cdecl("SDL_GetWindowID") public func SDL_GetWindowID(_ window: UnsafeRawPointer?) -> UInt32 { 1 }
@_cdecl("SDL_GetWindowWMInfo") public func SDL_GetWindowWMInfo(_ window: UnsafeRawPointer?, _ info: UnsafeMutableRawPointer?) -> Int32 { 0 }
@_cdecl("SDL_HideWindow") public func SDL_HideWindow(_ window: UnsafeRawPointer?) {}
@_cdecl("SDL_ShowWindow") public func SDL_ShowWindow(_ window: UnsafeRawPointer?) {}
@_cdecl("SDL_RaiseWindow") public func SDL_RaiseWindow(_ window: UnsafeRawPointer?) {}
@_cdecl("SDL_SetWindowTitle") public func SDL_SetWindowTitle(_ window: UnsafeRawPointer?, _ title: UnsafePointer<CChar>?) {}
@_cdecl("SDL_SetWindowSize") public func SDL_SetWindowSize(_ window: UnsafeRawPointer?, _ w: Int32, _ h: Int32) { size = (w, h) }
@_cdecl("SDL_StartTextInput") public func SDL_StartTextInput() {}
/// The app under test does not get this Mac's clipboard.
@_cdecl("SDL_GetClipboardText") public func SDL_GetClipboardText() -> UnsafeMutablePointer<CChar>? { strdup("") }
@_cdecl("SDL_SetClipboardText") public func SDL_SetClipboardText(_ text: UnsafePointer<CChar>?) -> Int32 { 0 }
@_cdecl("SDL_free") public func SDL_free(_ memory: UnsafeMutableRawPointer?) { free(memory) }
