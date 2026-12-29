import Foundation
import MobileRigShell
import MobileRigStream

/// The Thunderbolt cable between the two Macs, which macOS shows as a network of its own.
public enum Bridge {
    public static let rigAddress = RigLink.cableAddress
    public static let macAddress = "10.0.0.2"

    public struct State: Sendable, Equatable {
        /// A cable with a Mac at the other end.
        public var isConnected = false
        /// This Mac's fixed address on it, if it has one.
        public var address: String?
        /// Whether that address can pair with a rig. A Mac that was the spare one still holds the rig's, and
        /// would be calling itself.
        public var isMacSide: Bool { address.map { $0.hasPrefix("10.0.0.") && $0 != Bridge.rigAddress } ?? false }
        public init(isConnected: Bool = false, address: String? = nil) { (self.isConnected, self.address) = (isConnected, address) }
    }

    /// Only bridge0 is Thunderbolt: bridge100 and up are Internet Sharing and virtual machines.
    public static func state() async -> State {
        guard let result = try? await Shell.run("/sbin/ifconfig", ["bridge0"]), result.ok else { return State() }
        return read(result.out)
    }

    static func read(_ text: String) -> State {
        // An address macOS gave itself (169.254) reaches nobody.
        let address = text.matches(of: /inet (\d{1,3}(\.\d{1,3}){3})\s/).map { String($0.1) }.first { !$0.hasPrefix("169.254.") }
        return State(isConnected: text.contains("status: active"), address: address)
    }

    /// Gives this Mac its address on the cable. macOS asks for the password.
    public static func setAddress(_ address: String) async throws {
        try await Shell.asRoot(script, arguments: [address], because: "MobileRig wants to set this Mac's address on the Thunderbolt cable.")
    }

    /// The rig does the same in Rig/system.sh, so that it asks for the password once.
    static let script = """
        set -euo pipefail
        ADDRESS="$1"
        SERVICE=$(networksetup -listallnetworkservices | sed 's/^\\*//' | grep -i 'thunderbolt bridge' | head -1 || true)
        if [ -z "$SERVICE" ]; then echo 'This Mac has no Thunderbolt Bridge in its network settings.' >&2; exit 1; fi
        has_address() { [[ "$(ifconfig bridge0 2>/dev/null)" == *"inet $ADDRESS "* ]]; }
        if ! has_address; then
          networksetup -setnetworkserviceenabled "$SERVICE" on
          networksetup -setmanual "$SERVICE" "$ADDRESS" 255.255.255.0
          for _ in 1 2 3 4 5; do has_address && break; sleep 1; done
          # macOS sometimes keeps the address it made up until the service restarts.
          if ! has_address; then
            networksetup -setnetworkserviceenabled "$SERVICE" off
            sleep 2
            networksetup -setnetworkserviceenabled "$SERVICE" on
          fi
        fi

        """
}
