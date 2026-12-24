import SwiftUI

/// Every empty place says the same: a symbol, what is missing, one line on what to do, and at most one
/// grey button (the two ways to pair count as one).
struct EmptyState<Actions: View>: View {
    let title: String
    let symbol: String
    var line: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            if let line { Text(line) }
        } actions: {
            actions.buttonBorderShape(.capsule).controlSize(.large)
        }
        // Outlines: the default fills a phone's screen in halfway.
        .symbolRenderingMode(.monochrome)
    }
}

extension EmptyState where Actions == EmptyView {
    init(title: String, symbol: String, line: String? = nil) {
        self.init(title: title, symbol: symbol, line: line) {}
    }
}

/// The one wording for a Mac with no phone, wherever its phones are listed.
struct NoPhones: View {
    static var line: String {
        "Android 11 or later: pair it on the same Wi-Fi, and it shows while Wireless debugging is on. "
            + (DeviceHub.app == nil ? "iPhone: this needs Xcode 27." : "iPhone with iOS 27: pair it in Device Hub, with Developer Mode on.")
    }

    var body: some View {
        EmptyState(title: "No phones yet", symbol: "iphone.gen3", line: Self.line) { PairButtons() }
    }
}
