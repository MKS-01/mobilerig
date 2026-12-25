import AppKit
import MobileRigStream
import SwiftUI

/// One device's log, in a window of its own: the device's window stays only the device.
struct LogWindow: View {
    let avd: String
    let rig: RigModel
    @Environment(\.openWindow) private var openWindow

    private var name: String { rig.device(avd)?.name ?? "Device" }

    var body: some View {
        let log = rig.log(of: avd)
        LogView(name: name, log: log) {
            if !log.isFollowing {
                EmptyState(title: "No logs yet", symbol: "text.alignleft", line: "Lines arrive while \(name)’s window is open and the device is running.") {
                    Button("Open the window") { openWindow(id: "device", value: rig.windowID(avd)) }
                }
            } else {
                EmptyState(title: "Waiting for logs", symbol: "text.alignleft", line: rig.device(avd)?.platform == .ios
                    ? "Only apps you install are shown. os_log and NSLog get here, print() does not." : "Nothing logged yet.")
            }
        }
        .onAppear { rig.logOpened(avd) }
        .onDisappear { rig.logClosed(avd) }
    }
}

/// Log lines with their search, levels and details. `none` shows while there are no lines at all.
struct LogView<None: View>: View {
    let name: String
    @Bindable var log: DeviceLog
    @ViewBuilder let none: None
    @State private var selected: [DeviceLog.Entry] = []
    @State private var isAtEnd = true
    @FocusState private var isSearching: Bool

    var body: some View {
        VStack(spacing: 0) {
            LogTable(entries: log.shown, selected: $selected, isAtEnd: $isAtEnd)
                .overlay { if log.shown.isEmpty { empty } }
            if selected.count == 1, let entry = selected.first {
                Divider()
                detail(entry)
            }
        }
        .frame(minWidth: 520, minHeight: 280)
        .navigationTitle("\(name) Logs")
        .navigationSubtitle(subtitle)
        .searchable(text: $log.search, prompt: "Tag or text")
        .searchFocused($isSearching)
        .background { Button("Find") { isSearching = true }.keyboardShortcut("f").hidden() }
        .toolbar {
            ToolbarItem {
                Picker("Show", selection: $log.minimum) {
                    ForEach(LogLine.Level.choices, id: \.self) { Text($0.andUp).tag($0) }
                }
                .help("The least serious lines to show")
            }
            ToolbarItemGroup {
                Button("Latest", systemImage: "arrow.down.to.line") { isAtEnd = true }
                    .help("Go to the latest line and follow")
                    .disabled(isAtEnd)
                Button("Clear", systemImage: "trash") { log.clear() }
                    .help("Clear the lines shown here")
                    .keyboardShortcut("k")
                    .disabled(log.count == 0)
            }
        }
    }

    private var subtitle: String {
        let lines = log.shown.count == log.count
            ? "\(log.count.formatted()) lines" : "\(log.shown.count.formatted()) of \(log.count.formatted()) lines"
        return log.isFollowing ? lines : "\(lines) · not following"
    }

    @ViewBuilder private var empty: some View {
        if log.count > 0 {
            EmptyState(title: "No lines match", symbol: "line.3.horizontal.decrease", line: "Search for something else, or show less serious lines.") {
                Button("Show all lines") { (log.search, log.minimum) = ("", .verbose) }
            }
        } else {
            none
        }
    }

    /// The whole message: the table has room for its first line only.
    private func detail(_ entry: DeviceLog.Entry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(entry.line.level.name) · \(entry.line.tag) · process \(String(entry.line.pid))")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(entry.line.msg).font(.system(.callout, design: .monospaced))
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .frame(height: 96)
    }
}

extension LogLine.Level {
    /// Fatal is never the least to show: errors include it.
    static let choices: [Self] = [.verbose, .debug, .info, .warning, .error]

    /// This level and the more serious ones.
    var andUp: String {
        switch self {
        case .verbose: "Everything"
        case .debug: "Debug and up"
        case .info: "Info and up"
        case .warning: "Warnings and errors"
        case .error, .fatal: "Errors"
        }
    }

    var name: String {
        switch self {
        case .verbose: "Verbose"
        case .debug: "Debug"
        case .info: "Info"
        case .warning: "Warning"
        case .error: "Error"
        case .fatal: "Fatal"
        }
    }
}

/// An AppKit table: it stays quick with thousands of lines and hundreds more a second.
private struct LogTable: NSViewRepresentable {
    let entries: [DeviceLog.Entry]
    @Binding var selected: [DeviceLog.Entry]
    /// Following the newest line. Scrolling up stops it, scrolling back down starts it again.
    @Binding var isAtEnd: Bool

    private enum Column: String, CaseIterable { case level, time, tag, message }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = CopyingTable()
        table.style = .fullWidth
        table.rowHeight = 18
        table.usesAutomaticRowHeights = false
        table.intercellSpacing = NSSize(width: 10, height: 0)
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for (column, title, width) in [(Column.level, "", 18.0), (.time, "Time", 88), (.tag, "Tag", 140), (.message, "Message", 400)] {
            let item = NSTableColumn(identifier: .init(column.rawValue))
            item.title = title
            item.width = width
            item.minWidth = min(width, 60)
            if column == .level || column == .time { (item.minWidth, item.maxWidth) = (width, width) }
            table.addTableColumn(item)
        }
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.copied = { [weak coordinator = context.coordinator] in coordinator?.selection.map(\.text).joined(separator: "\n") ?? "" }
        table.setAccessibilityLabel("Log lines")

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.table = table
        NotificationCenter.default.addObserver(
            context.coordinator, selector: #selector(Coordinator.scrolled), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) { context.coordinator.update(to: self) }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private var view: LogTable
        private var entries: [DeviceLog.Entry] = []
        weak var table: NSTableView?
        private var isUpdating = false

        init(_ view: LogTable) { self.view = view }

        var selection: [DeviceLog.Entry] { table?.selectedRowIndexes.filter { $0 < entries.count }.map { entries[$0] } ?? [] }

        func update(to view: LogTable) {
            self.view = view
            guard let table else { return }
            isUpdating = true
            defer { isUpdating = false }
            let old = entries, new = view.entries
            if new.count >= old.count, new.first?.id == old.first?.id || old.isEmpty,
                old.isEmpty || new[old.count - 1].id == old[old.count - 1].id
            {
                entries = new
                if new.count > old.count { table.noteNumberOfRowsChanged() }
            } else {
                reload(table, with: new)
            }
            if view.isAtEnd, !new.isEmpty { table.scrollRowToVisible(new.count - 1) }
        }

        /// Filtered or cut back: the same lines stay selected, and the same one at the top.
        private func reload(_ table: NSTableView, with new: [DeviceLog.Entry]) {
            let kept = Set(selection.map(\.id))
            let top = table.rows(in: table.visibleRect).location
            let topID = top < entries.count ? entries[top].id : nil
            entries = new
            table.reloadData()
            table.selectRowIndexes(IndexSet(new.indices.filter { kept.contains(new[$0].id) }), byExtendingSelection: false)
            if !view.isAtEnd, let topID, let row = new.firstIndex(where: { $0.id >= topID }) {
                table.scroll(NSPoint(x: 0, y: table.rect(ofRow: row).minY))
            }
            // Not while SwiftUI is still updating.
            Task { self.report() }
        }

        private func report() {
            let now = selection
            if now != view.selected { view.selected = now }
        }

        @objc func scrolled() {
            guard !isUpdating, let table, let scroll = table.enclosingScrollView else { return }
            let isAtEnd = scroll.contentView.bounds.maxY >= table.frame.maxY - table.rowHeight
            if isAtEnd != view.isAtEnd { Task { self.view.isAtEnd = isAtEnd } }
        }

        func tableViewSelectionDidChange(_ notification: Notification) { if !isUpdating { report() } }

        func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, let kind = Column(rawValue: column.identifier.rawValue), row < entries.count else { return nil }
            let line = entries[row].line
            let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? NSTableCellView
                ?? Self.cell(column.identifier, hasImage: kind == .level)
            let isQuiet = line.level < .info
            switch kind {
            case .level:
                cell.imageView?.image = line.level.image
                cell.imageView?.contentTintColor = line.level >= .error ? .systemRed : .systemYellow
                cell.textField?.stringValue = line.level.image == nil ? line.level.rawValue : ""
                cell.textField?.textColor = .tertiaryLabelColor
            case .time:
                cell.textField?.stringValue = DeviceLog.clock(line.time)
                cell.textField?.textColor = .secondaryLabelColor
            case .tag:
                cell.textField?.stringValue = line.tag
                cell.textField?.textColor = .secondaryLabelColor
            case .message:
                cell.textField?.stringValue = line.msg.prefix { !$0.isNewline }.description
                cell.textField?.textColor = isQuiet ? .secondaryLabelColor : .labelColor
            }
            return cell
        }

        private static func cell(_ id: NSUserInterfaceItemIdentifier, hasImage: Bool) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = id
            let text = NSTextField(labelWithString: "")
            text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            text.lineBreakMode = .byTruncatingTail
            var views: [NSView] = [text]
            cell.textField = text
            if hasImage {
                let image = NSImageView()
                image.symbolConfiguration = .init(pointSize: 11, weight: .regular)
                cell.imageView = image
                text.alignment = .center
                views.append(image)
            }
            for view in views {
                view.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(view)
                NSLayoutConstraint.activate([
                    view.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                    view.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                    view.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
            }
            return cell
        }
    }
}

extension LogLine.Level {
    /// Only what needs a look has a symbol; the rest keep their letter.
    fileprivate var image: NSImage? {
        switch self {
        case .verbose, .debug, .info: nil
        case .warning: NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Warning")
        case .error, .fatal: NSImage(systemSymbolName: "xmark.octagon.fill", accessibilityDescription: "Error")
        }
    }
}

/// Edit, Copy takes the selected lines.
private final class CopyingTable: NSTableView {
    var copied: () -> String = { "" }

    @objc func copy(_ sender: Any?) {
        let text = copied()
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(copy(_:)) ? !selectedRowIndexes.isEmpty : super.validateUserInterfaceItem(item)
    }
}
