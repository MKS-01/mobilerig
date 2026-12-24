import Foundation

/// Apple's screen offer, narrowed to what this program reads: H.264, with no long-term reference pictures,
/// which the receiver would have to acknowledge. The offer itself comes from macOS (Negotiator).
public enum Offer {
    /// H.264's RTP payload type in Apple's offers; HEVC's is 100.
    public static let h264: UInt8 = 123

    // Field numbers as Apple's own classes name them: VCMediaNegotiationBlob, …VideoSettings, …VideoPayloadSettings.
    private enum Field {
        static let screenSettings = 5
        static let payloads = 3, longTermReferences = 7
        static let payload = 1
    }

    /// Nil if the offer is not shaped as expected, or has no H.264.
    public static func narrowed(_ offer: Data) -> Data? {
        let key = "avcMediaStreamNegotiatorMediaBlob"
        guard var list = try? PropertyListSerialization.propertyList(from: offer, format: nil) as? [String: Any],
            let packed = list[key] as? Data, let blob = inflate(packed), var media = Message(blob),
            let at = media.fields.firstIndex(where: { $0.number == Field.screenSettings }),
            case .bytes(let raw) = media.fields[at].value, var screen = Message(raw)
        else { return nil }

        screen.fields.removeAll { field in
            guard field.number == Field.payloads, case .bytes(let one) = field.value else { return false }
            return Message(one)?.number(Field.payload) != UInt64(h264)
        }
        guard screen.fields.contains(where: { $0.number == Field.payloads }) else { return nil }
        for i in screen.fields.indices where screen.fields[i].number == Field.longTermReferences {
            screen.fields[i].value = .number(0)
        }
        media.fields[at].value = .bytes(screen.data)
        guard let repacked = deflate(media.data) else { return nil }
        list[key] = repacked
        return try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
    }

    // zlib (RFC 1950) around deflate, which is all that Foundation reads and writes.
    private static func inflate(_ data: Data) -> Data? {
        guard data.count > 6, data.first == 0x78 else { return nil }
        return try? (data.dropFirst(2).dropLast(4) as NSData).decompressed(using: .zlib) as Data
    }

    private static func deflate(_ data: Data) -> Data? {
        guard let body = try? (data as NSData).compressed(using: .zlib) as Data else { return nil }
        var (low, high): (UInt32, UInt32) = (1, 0)
        for byte in data {
            low = (low + UInt32(byte)) % 65521
            high = (high + low) % 65521
        }
        return Data([0x78, 0xDA]) + body + withUnsafeBytes(of: (high << 16 | low).bigEndian) { Data($0) }
    }
}

/// One protobuf message as its fields, in order, so what is not understood goes back as it came.
struct Message {
    enum Value { case number(UInt64), bytes(Data), eight(Data), four(Data) }
    struct Field { let number: Int; var value: Value }

    var fields: [Field] = []

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        var at = 0
        func varint() -> UInt64? {
            var value: UInt64 = 0
            for shift in stride(from: 0, to: 64, by: 7) {
                guard at < bytes.count else { return nil }
                defer { at += 1 }
                value |= UInt64(bytes[at] & 0x7F) << UInt64(shift)
                if bytes[at] < 0x80 { return value }
            }
            return nil
        }
        func take(_ count: UInt64) -> Data? {
            guard count <= UInt64(bytes.count - at) else { return nil }
            defer { at += Int(count) }
            return Data(bytes[at..<at + Int(count)])
        }
        while at < bytes.count {
            guard let tag = varint(), let number = Int(exactly: tag >> 3), number > 0 else { return nil }
            let value: Value? =
                switch tag & 7 {
                case 0: varint().map(Value.number)
                case 1: take(8).map(Value.eight)
                case 2: varint().flatMap(take).map(Value.bytes)
                case 5: take(4).map(Value.four)
                default: nil
                }
            guard let value else { return nil }
            fields.append(Field(number: number, value: value))
        }
    }

    func number(_ field: Int) -> UInt64? {
        for case let one in fields where one.number == field {
            if case .number(let value) = one.value { return value }
        }
        return nil
    }

    var data: Data {
        var out = Data()
        func varint(_ value: UInt64) {
            var value = value
            while value >= 0x80 {
                out.append(UInt8(value & 0x7F) | 0x80)
                value >>= 7
            }
            out.append(UInt8(value))
        }
        for field in fields {
            let tag = UInt64(field.number) << 3
            switch field.value {
            case .number(let value): varint(tag); varint(value)
            case .eight(let raw): varint(tag | 1); out.append(raw)
            case .bytes(let raw): varint(tag | 2); varint(UInt64(raw.count)); out.append(raw)
            case .four(let raw): varint(tag | 5); out.append(raw)
            }
        }
        return out
    }
}
