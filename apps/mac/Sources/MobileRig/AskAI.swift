import AppKit
import MobileRigSetup
import SwiftUI

/// The two ways to hand a prompt to the person's own agent, as menu items or an alert's buttons.
struct AskAI: View {
    /// The project's folder on this Mac, where a new session starts; asked for when not known.
    let folder: URL?
    let prompt: () async -> String

    init(folder: URL?, prompt: @escaping () async -> String) { (self.folder, self.prompt) = (folder, prompt) }
    init(prompt: String, folder: URL?) { self.init(folder: folder) { prompt } }

    var body: some View {
        if Self.hasClaudeCode {
            Button(folder == nil ? "Open in Claude Code…" : "Open in Claude Code", systemImage: "terminal") {
                guard let folder = folder ?? AppPicker.projectFolder("Choose your project's folder. Claude Code opens there.") else { return }
                Task { Self.open(await prompt(), in: folder) }
            }
        }
        Button("Copy Prompt", systemImage: "document.on.document") {
            Task { Self.copy(await prompt()) }
        }
    }

    /// Only offered where something answers the link.
    static var hasClaudeCode: Bool { NSWorkspace.shared.urlForApplication(toOpen: URL(string: "claude-cli://open")!) != nil }

    static func open(_ prompt: String, in folder: URL) {
        if let link = AIPrompt.claudeCode(prompt, in: folder) { NSWorkspace.shared.open(link) }
    }

    static func copy(_ prompt: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
    }
}
