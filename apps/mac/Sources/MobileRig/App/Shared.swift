import AppKit
import SwiftUI

/// For work that goes on for as long as a view is on screen: its task is canceled with it.
func untilCanceled() async {
    while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
}

extension NSPasteboard {
    static func copy(_ text: String) {
        general.clearContents()
        general.setString(text, forType: .string)
    }
}

extension OpenWindowAction {
    /// Opens it in front: from the menu bar another app is active.
    func inFront(_ id: String, _ value: some Codable & Hashable) {
        self(id: id, value: value)
        NSApp.activate()
    }
}

extension Int {
    /// Bytes of memory in whole GB, as About This Mac counts them.
    var memoryGB: Int { Int((Double(self) / 1_073_741_824).rounded()) }
}
