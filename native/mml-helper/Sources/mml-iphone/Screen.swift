import Foundation
import PhoneWire

/// The stream: packets in, pictures on stdout as they come, reports back. Nothing is queued: a reader
/// that falls behind holds this up, packets are lost, and the next key picture is asked for.
enum Screen {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var goodbye: (() -> Void)?

    static func end() -> Never {
        lock.withLock { goodbye }?()
        exit(0)
    }

    static func run(socket: Socket, session: Session, size: (width: Int, height: Int)) {
        var assembler = Assembler()
        var feedback = Feedback(session)
        let bye = feedback.goodbye
        lock.withLock { goodbye = { socket.send(bye, port: session.phonePort) } }
        write(Frame.start)
        write(Frame.size(width: size.width, height: size.height))

        let start = DispatchTime.now().uptimeNanoseconds
        var shown = false
        var heard = 0.0
        var config: [UInt8] = []
        while true {
            let now = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
            if !shown, now > 10 {
                socket.send(bye, port: session.phonePort)
                die("The iPhone sent no picture. Wake it, then try again.")
            }
            let data = socket.receive()
            if data != nil { heard = now }
            if shown, now - heard > 8 {
                socket.send(bye, port: session.phonePort)
                die("The iPhone stopped sending. Wake it, then try again.")
            }
            if let data, let packet = Packet(data, from: session.phoneSource) {
                if let ack = feedback.heard(packet) { socket.send(ack, port: session.phonePort) }
                for picture in assembler.push(packet) {
                    if let sets = picture.config, sets != config {
                        config = sets
                        write(Frame.config(sets))
                    }
                    guard !config.isEmpty else { continue }
                    write(Frame.picture(picture))
                    if !shown { note("first picture") }
                    shown = true
                }
            }
            for report in feedback.due(at: now, needsKey: assembler.needsKey) { socket.send(report, port: session.phonePort) }
        }
    }

    private static func write(_ data: Data) {
        data.withUnsafeBytes { raw in
            var at = 0
            while at < raw.count {
                let n = Foundation.write(STDOUT_FILENO, raw.baseAddress! + at, raw.count - at)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { end() }  // nobody is reading any more
                at += n
            }
        }
    }
}
