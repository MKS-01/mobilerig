// The answer and the start request are adapted from tddworks/baguette (Apache-2.0, see NOTICE).
import Foundation

/// The words around one screen session: the request that starts it, what CoreDevice answers, and the
/// tunnel it runs over.
public struct Session: Equatable {
    public let phonePort: UInt16
    public let phoneSource: UInt32
    public let ourSource: UInt32

    /// CoreDevice's `StartResponse` as JSON, or nil when it does not say where the stream comes from.
    public init?(answer: Data) {
        guard let all = try? JSONSerialization.jsonObject(with: answer) as? [String: Any],
            let config = (all["connection"] as? [String: Any])?["streamConfig"] as? [String: Any],
            let port = (config["SourcePort"] as? NSNumber)?.uint16Value, port > 0,
            let phone = (config["LocalSSRC"] as? NSNumber)?.uint32Value,
            let ours = (config["RemoteSSRC"] as? NSNumber)?.uint32Value
        else { return nil }
        (phonePort, phoneSource, ourSource) = (port, phone, ours)
    }

    /// CoreDevice's `StartRequest` as JSON: the main display's video, sent to this Mac's end of the tunnel.
    public static func startRequest(offer: Data, host: String, port: UInt16, session: UUID = UUID()) -> Data {
        let request: [String: Any] = [
            "timeout": 20, "type": "video", "direction": "output",
            "negotiatorOffer": offer.base64EncodedString(), "clientSupportedFeatures": 140,
            // CoreDevice 699 calls them hostIP and hostPort; each version ignores the other's.
            "receiverIP": host, "receiverPort": Int(port), "hostIP": host, "hostPort": Int(port),
            "options": [
                "CoreDeviceVideoDisplayMode": ["string": "DisplayByID"],
                "VideoStreamForDisplayID": ["int": 1],
                "AVCMediaStreamNegotiatorAccessNetworkType": ["int": 1],
                "AVCMediaStreamNegotiatorTransportProtocolType": ["int": 2],
                "avcMediaStreamOptionClientSessionID": ["uuid": session.uuidString],
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: request)) ?? Data()
    }
}

public enum Tunnel {
    /// This Mac's end of the tunnel to `phone`: the one address on the same /64. Nil unless the
    /// phone's address is a private (unique local) one, so nothing is ever bound on a real network.
    public static func mac(facing phone: String, among addresses: [String]) -> String? {
        guard let far = bytes(phone), far[0] & 0xFE == 0xFC else { return nil }
        return addresses.first {
            guard let near = bytes($0) else { return false }
            return near != far && near.prefix(8) == far.prefix(8)
        }
    }

    public static func bytes(_ address: String) -> [UInt8]? {
        var raw = in6_addr()
        guard inet_pton(AF_INET6, address, &raw) == 1 else { return nil }
        return withUnsafeBytes(of: &raw) { Array($0) }
    }
}
