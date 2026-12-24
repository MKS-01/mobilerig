import AppKit
import MobileRigSetup
import SwiftUI

/// The two ways to hand a prompt to the person's own agent, as menu items or an alert's buttons.
struct AskAI: View {
    let prompt: String
    /// The project's folder on this Mac, where a new session starts; asked for when not known.
    let folder: URL?

    var body: some View {
        // Only offered where something answers the link.
        if NSWorkspace.shared.urlForApplication(toOpen: URL(string: "claude-cli://open")!) != nil {
            Button(folder == nil ? "Open in Claude Code…" : "Open in Claude Code", systemImage: "terminal") {
                guard let folder = folder ?? AppPicker.projectFolder("Choose your project's folder. Claude Code opens there."),
                    let link = AIPrompt.claudeCode(prompt, in: folder)
                else { return }
                NSWorkspace.shared.open(link)
            }
        }
        Button("Copy Prompt", systemImage: "document.on.document") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(prompt, forType: .string)
        }
    }
}
