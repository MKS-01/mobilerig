import AppKit
import MobileRigSetup
import ServiceManagement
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
        let words = "Every paired Mac is removed and has to pair again. Running devices and builds stop. The tools, the devices and the build user stay."
        guard ask("Reset this rig?", words) else { return }
        do {
            try await Reset.rig()
            startAgain()
        } catch { tell("The rig was not reset", error.localizedDescription) }
    }

    private func resetMac() async {
        // A pairing that stopped halfway has a login on the rig too, and leaves its files here.
        let folder = URL.homeDirectory.appending(path: ".mobilerig/rigs").path
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder))?.isEmpty == false else {
            let words = "The app forgets its settings and its list of phones. Your phones stay paired with this Mac."
            if ask("Reset this Mac?", words) { startAgain() }
            return
        }
        let rig = RigModel.savedName, shown = RigModel.shownName(of: rig)
        let words = "\(shown) forgets this Mac, and this Mac forgets \(shown). The SSH key pairing added is removed from it. With no other Mac paired, devices and builds running there stop."
        guard ask("Reset this Mac?", words) else { return }
        do {
            if try await !Reset.leave(rig) {
                tell("This Mac can still log in to \(shown)", "It has a key there that pairing did not add. Remove it on \(shown) if you don't want that.")
            }
        } catch {
            let words = "\(error.localizedDescription) Reset this Mac anyway, then use Reset on the rig to remove it there."
            guard ask("\(shown) may still let this Mac in", words, do: "Reset anyway") else { return }
        }
        Reset.forget(rig)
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
        try? SMAppService.mainApp.unregister()
        if let name = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: name) }
        UserDefaults.standard.set(true, forKey: Role.wasReset)
        let next = Process()
        next.executableURL = URL(filePath: "/bin/sh")
        // Once this one has gone, and without its windows.
        let wait = "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open -F \"$0\""
        next.arguments = ["-c", wait, Bundle.main.bundlePath]
        try? next.run()
        NSApp.terminate(nil)
    }
}
