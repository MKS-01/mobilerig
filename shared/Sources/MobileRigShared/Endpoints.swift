// Every fixed address and port MobileRig uses, written once for the server and the app. Scripts that can't import
// Swift write them out, and a test holds those to this file.

public enum Endpoints {
    public enum Address {
        public static let loopback = "127.0.0.1"
        public static let loopback6 = "::1"
        /// The rig's end of the Thunderbolt cable, the one address its mobilerigd listens on there. The app never reads it
        /// from ~/.ssh/config: an older entry there would send it where nothing answers.
        public static let rig = "10.0.0.1"
        /// The other Mac's end.
        public static let mac = "10.0.0.2"
        /// What both ends begin with.
        public static let cablePrefix = "10.0.0."
        /// One macOS gave itself begins with this, and reaches nobody.
        public static let selfAssignedPrefix = "169.254."
    }

    public enum Port {
        /// mobilerigd on the rig.
        public static let server = 7412
        /// The app's pairing listener on the rig, open only while pairing is.
        public static let pairing = 7413
        public static let ssh = 22
        public static let adb = 5037
        /// Each emulator takes two of these: its console, an even number, and its adb port just above.
        public static let emulators = 5554...5683
        /// An emulator's gRPC is as far from the first of these as its console is from the first console.
        public static let emulatorGRPC = 8554...8682
        /// What a dev server on the Mac may use, apart from the reserved ones.
        public static let devServer = 1024...65535
        /// The rig's own, which no dev server gets.
        public static let reserved = [adb...adb, emulators, server...pairing, emulatorGRPC]
    }
}
