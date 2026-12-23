/// What this Mac is, as picked on first launch.
public enum Role: String, Sendable {
    /// The one the person works on.
    case mac
    /// The spare one, which runs the devices.
    case rig

    /// Nil until the first run is over. A Mac that was paired before the app asked has its answer already.
    public static func resolve(saved: String?, unfinished: String?, isPinned: Bool) -> Role? {
        let saved = saved.flatMap(Role.init)
        if saved == .rig { return .rig }
        // The rig is still setting up: the Macs have swapped certificates, and the first run has not ended.
        if unfinished != nil { return nil }
        return saved ?? (isPinned ? .mac : nil)
    }
}
