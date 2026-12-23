import AppKit
import LabSetup
import SwiftUI

/// Back to the first page, on either Mac, after asking.
struct ResetButton: View {
    let isRig: Bool
    @State private var isWorking = false

    var body: some View {
        Button("Reset…") {
            Task {
                isWorking = true
                await isRig ? resetRig() : resetMac()
                isWorking = false
            }
        }
        .buttonBorderShape(.capsule)
        .disabled(isWorking)
    }

    private func resetRig() async {
        let words = "Every paired Mac is removed and has to pair again. A build running now stops. The tools, the devices and the build user stay."
        guard ask("Reset this rig?", words) else { return }
        do {
            try await Reset.rig()
            startAgain()
        } catch { tell("The rig was not reset", error.localizedDescription) }
    }

    private func resetMac() async {
        let rig = RigModel.savedName
        let words = "\(rig) forgets this Mac, and this Mac forgets \(rig). SSH to it stops working until you pair again. The tools and devices on the rig stay."
        guard ask("Reset this Mac?", words) else { return }
        do { try await Reset.leave(rig) } catch {
            let words = "\(error.localizedDescription) Reset this Mac anyway, and use Reset on the rig to remove it there."
            guard ask("\(rig) still lets this Mac in", words, do: "Reset anyway") else { return }
        }
        Reset.forgetRigs()
        startAgain()
    }

    private func ask(_ title: String, _ words: String, do action: String = "Reset") -> Bool {
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = (title, words)
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func tell(_ title: String, _ words: String) {
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = (title, words)
        alert.runModal()
    }

    /// Forgets the app's settings and opens it afresh, so nothing in memory outlives the reset.
    private func startAgain() {
        if let name = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: name) }
        let next = Process()
        next.executableURL = URL(filePath: "/bin/sh")
        // Once this one has gone, and without its windows.
        let wait = "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open -F \"$0\""
        next.arguments = ["-c", wait, Bundle.main.bundlePath]
        try? next.run()
        NSApp.terminate(nil)
    }
}
