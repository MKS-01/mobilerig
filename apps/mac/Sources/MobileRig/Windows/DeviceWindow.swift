import AVFoundation
import MobileRigStream
import SwiftUI

struct DeviceWindow: View {
    @State private var model: DeviceModel
    @State private var display = AVSampleBufferDisplayLayer()
    @State private var attempt = 0
    @State private var showsBar = false
    @State private var fitsTitle = false
    @State private var isTargeted = false
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorSchemeContrast) private var contrast

    init(avd: String, rig: RigModel) {
        _model = State(initialValue: DeviceModel(avd: avd, rig: rig))
    }

    private var stream: StreamSnapshot { model.stream }

    private var device: DeviceBody {
        DeviceBody(picture: stream.pictureSize, name: model.isApp ? "Pixel 8" : model.device?.name, isIOS: model.isIOS)
    }

    var body: some View {
        GeometryReader { space in
            let bounds = CGRect(origin: .zero, size: space.size).insetBy(dx: WindowChrome.margin, dy: WindowChrome.margin)
            let screen = device.layout(in: bounds).screen
            let corners = device.cornerClip(screen: screen)
            let clip = UnevenRoundedRectangle(cornerRadii: corners, style: .circular)
            ZStack {
                clip.fill(.black)
                DeviceScreen(
                    display: display, pictureSize: stream.pictureSize, corners: corners, send: model.send
                )
                .accessibilityLabel(screenLabel)
                .accessibilityHint("Click to tap, drag to swipe, type to enter text")
                if !model.isLive {
                    // The last picture may still be up after a lost link: keep the words readable.
                    clip.fill(.black.opacity(0.8))
                    EmptyScreen(model: model) { attempt += 1 }
                }
                if isTargeted, model.device?.state == .running {
                    clip.fill(.black.opacity(0.6))
                    DropHint(isIOS: model.isIOS, handset: model.isIPhone ? model.handset : nil)
                }
                ScreenMessage(
                    stream: stream, note: model.note, install: model.install, isLive: model.isLive,
                    // Two Macs can have a device of one name. A wide window says it in its title.
                    place: !model.isLive || (showsBar && !fitsTitle) ? model.placeName : nil, isHere: model.rig.isHere)
            }
            .animation(.easeOut(duration: 0.15), value: isTargeted)
            .frame(width: screen.width, height: screen.height)
            .position(x: screen.midX, y: screen.midY)
            // The iPhone Duo keeps Apple's body as it is: no hinge shading of ours on it.
            let isHalfOpen = model.isLive && model.posture == .half && !model.isIOS
            Canvas { context, size in
                // Each on its own copy: drawing the body leaves the context turned with the device.
                var upright = context
                device.draw(in: &upright, bounds: bounds)
                if isHalfOpen {
                    var bend = context
                    device.drawBend(in: &bend, bounds: bounds)
                }
                if contrast == .increased {
                    context.stroke(device.outline(in: bounds), with: .color(Color(white: 0.8)), lineWidth: 1)
                }
            }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay { ResizeGrips(device: device, model: model) }
        .dropDestination(for: URL.self) { files, _ in
            Task { await model.install(files) }
            return true
        } isTargeted: { isTargeted = $0 }
        // Behind the screen, so the body can be dragged like a title bar and the screen can't.
        .background { DragArea(device: device) }
        .background(alignment: .top) { BarBackground().opacity(showsBar ? 1 : 0) }
        .background { WindowChrome(device: device, model: model, showsBar: $showsBar).ignoresSafeArea() }
        .frame(minWidth: least.width + 2 * WindowChrome.margin, minHeight: least.height + 2 * WindowChrome.margin)
        .windowFullScreenBehavior(.disabled)
        .containerBackground(.clear, for: .window)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        // A phone held upright is too narrow for a title: the buttons matter more.
        .onGeometryChange(for: Bool.self) { $0.size.width >= 460 } action: { fitsTitle = $0 }
        .toolbar(removing: fitsTitle ? nil : .title)
        .task(id: [attempt, model.run]) { await model.run(on: display.sampleBufferRenderer) }
        .focusedSceneValue(model)
        .onAppear {
            let window = model.rig.windowID(model.avd)
            model.rig.windowOpened(model.avd) { dismissWindow(id: "device", value: window) }
        }
        .onDisappear { model.rig.windowClosed(model.avd) }
        // While there is no picture the rig's list says why.
        .task(id: model.isLive) { if !model.isLive, !model.isOnThisMac, !model.isApp { await model.rig.watch() } }
        .navigationTitle(model.name)
        .modifier(Subtitle(model: model))
        .toolbar {
            // Without a title nothing else holds the buttons at the right.
            if !fitsTitle { ToolbarSpacer(.flexible, placement: .primaryAction) }
            // Android's own three buttons, then what is done to the device itself.
            ToolbarItemGroup(placement: .primaryAction) {
                Group {
                    if !model.isIOS {
                        Button("Back", systemImage: "chevron.backward") { model.send(.key("GoBack")) }
                            .help("Back")
                    }
                    if !model.isApp {
                        Button("Home", systemImage: "circle") { model.send(.key("GoHome")) }
                            .help("Home")
                        Button("Recent Apps", systemImage: "square") { model.send(.key("AppSwitch")) }
                            .help("Recent apps")
                    }
                }
                .disabled(!model.canDrive)
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItemGroup(placement: .primaryAction) {
                Group {
                    if !model.isIPhone {
                        Button("Rotate", systemImage: model.rotateSymbol) { model.rotate() }
                            .help(model.isOnItsSide ? "Turn to portrait" : "Turn to landscape")
                    }
                    if !model.postures.isEmpty {
                        Menu("Fold", systemImage: model.posture.symbol) { PosturePicker(model: model) }
                            .menuIndicator(.hidden)
                            .help("Fold: \(model.posture.label)")
                    }
                }
                .disabled(!model.canDrive)
                // Watching is enough for a picture of it.
                Button("Screenshot", systemImage: "camera") { Task { await model.takeScreenshot() } }
                    .help("Save a screenshot to Downloads")
                    .disabled(!model.isLive)
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItemGroup(placement: .primaryAction) {
                if fitsTitle, !model.isIPhone {
                    Button("Logs", systemImage: "text.alignleft") { openWindow(id: model.logs.id, value: model.logs.value) }
                        .help("Show the device's logs")
                }
                Menu("More", systemImage: "ellipsis") { DeviceMenu(model: model) }
                    .menuIndicator(.hidden)
                    .help("Size, install an app, logs, stop")
            }
        }
    }

    private var least: CGSize { device.size(shortSide: WindowChrome.minShortSide) }

    private var screenLabel: String {
        let name = ["\(model.name) screen", model.placeName].compactMap(\.self).joined(separator: ", ")
        let held = model.isLive && !model.postures.isEmpty ? "\(name), \(model.posture.label.lowercased())" : name
        return model.isLive && !stream.mayDrive ? "\(held), view only" : held
    }
}

/// Apart from the window, so new figures every second draw only this again.
private struct Subtitle: ViewModifier {
    let model: DeviceModel

    func body(content: Content) -> some View { content.navigationSubtitle(text) }

    private var text: String {
        var parts = [model.placeName].compactMap(\.self)
        if model.isLive {
            if !model.stream.mayDrive { parts.append("View only") }
            parts.append("\(model.figures.fps) fps")
            if let ms = model.figures.roundTripMs { parts.append("\(ms.formatted(.number.precision(.fractionLength(1)))) ms") }
        }
        return parts.joined(separator: " · ")
    }
}

/// Closed, half open and open, with a tick on how the device is held now.
struct PosturePicker: View {
    let model: DeviceModel

    var body: some View {
        // Toggles, not a Picker: an inline Picker adds a divider above and below itself.
        ForEach(model.postures, id: \.self) { posture in
            Toggle(isOn: Binding(get: { model.posture == posture }, set: { _ in model.fold(to: posture) })) {
                Label(posture.label, systemImage: posture.symbol)
            }
        }
    }
}

extension Posture {
    var label: String {
        switch self {
        case .closed: "Closed"
        case .half: "Half open"
        case .open: "Open"
        }
    }

    var symbol: String {
        switch self {
        case .closed: "book.closed"
        case .half: "book"
        case .open: "rectangle.portrait.split.2x1"
        }
    }
}

/// Moves the window when the body around the screen is dragged.
private struct DragArea: View {
    let device: DeviceBody

    var body: some View {
        GeometryReader { space in
            let outline = device.outline(
                in: CGRect(origin: .zero, size: space.size).insetBy(dx: WindowChrome.margin, dy: WindowChrome.margin))
            // Black, not clear: macOS sends a click on a see-through pixel to the window behind.
            outline
                .stroke(.black.opacity(0.06), lineWidth: 2 * WindowChrome.margin)
                .allowsHitTesting(false)
            outline
                .fill(.black)
                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                .contentShape(outline)
                .gesture(WindowDragGesture())
        }
    }
}

/// The device has no window around it, so the title and buttons bring their own backdrop.
private struct BarBackground: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { space in
            BarMaterial()
                .overlay {
                    RoundedRectangle(cornerRadius: BarMaterial.radius)
                        .strokeBorder(contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.separator))
                }
                .frame(height: space.safeAreaInsets.top)
                .offset(y: -space.safeAreaInsets.top)
        }
    }
}

/// What is behind the window, blurred. The system makes it solid under Reduce Transparency.
private struct BarMaterial: NSViewRepresentable {
    static let radius = 18.0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .menu
        view.blendingMode = .behindWindow
        view.state = .active
        // A layer's corners don't clip what is blurred behind the window; a mask does.
        let radius = Self.radius
        let mask = NSImage(size: CGSize(width: 2 * radius + 1, height: 2 * radius + 1), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        view.maskImage = mask
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// What letting go of the file does.
private struct DropHint: View {
    let isIOS: Bool
    /// "iPhone" or "iPad" for a real one.
    let handset: String?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.and.arrow.down").font(.system(size: 34, weight: .light))
            Text("Drop to install").font(.headline)
            Text(handset.map { "An .app signed for this \($0)" } ?? (isIOS ? "A simulator .app or a .zip of one" : "An .apk")).font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(12)
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
    }
}

/// Why clicks do nothing while another Mac drives, and what the rig has to say.
private struct ScreenMessage: View {
    let stream: StreamSnapshot
    let note: StreamSnapshot.Notice?
    let install: RigModel.Install?
    let isLive: Bool
    /// The Mac it runs on, while that is worth saying.
    let place: String?
    let isHere: Bool
    @State private var notice: StreamSnapshot.Notice?

    var body: some View {
        VStack(spacing: 8) {
            Spacer()
            if let notice {
                label(notice.text, symbol: notice.isError ? "exclamationmark.triangle" : "info.circle")
            }
            if let install { progress(of: install) }
            if isLive, !stream.mayDrive { label("View only", symbol: "eye") }
            if let place { label(place, symbol: isHere ? "laptopcomputer" : "macmini") }
        }
        .padding(16)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.15), value: notice)
        .animation(.easeOut(duration: 0.15), value: install == nil)
        .animation(.easeOut(duration: 0.15), value: place)
        // News still shows once the screen is gone: the rig says why it shut the device down.
        .task(id: stream.notice?.id) { if isLive || stream.notice?.isError == false { await show(stream.notice) } }
        .task(id: note?.id) { await show(note) }
    }

    private func show(_ new: StreamSnapshot.Notice?) async {
        guard let new, !new.text.isEmpty else { return }
        notice = new
        AccessibilityNotification.Announcement(new.text).post()
        try? await Task.sleep(for: .seconds(5))
        if notice == new { notice = nil }
    }

    private func progress(of install: RigModel.Install) -> some View {
        InstallProgress(install: install)
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: 260)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
    }

    private func label(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
    }
}

/// What to show while there is no picture: why, and what to do about it.
private struct EmptyScreen: View {
    let model: DeviceModel
    let retry: () -> Void

    var body: some View {
        Group {
            if model.isApp {
                app
            } else if model.isIPhone {
                iPhone
            } else if model.isOnThisMac {
                wireless
            } else if let problem = model.rig.problem {
                EmptyState(title: "Can’t connect to \(model.rig.title)", symbol: "exclamationmark.triangle", line: problem) {
                    Button("Try again", action: retry)
                }
            } else {
                switch model.stream.status {
                case .streaming:
                    EmptyView()
                case .connecting:
                    ProgressView("Reaching \(model.rig.title)")
                case .waiting where model.stream.gaveUp:
                    EmptyState(title: "No picture from \(model.name)", symbol: "eye.slash", line: "It is running, but nothing arrives from it.") {
                        Button("Try again", action: retry)
                    }
                case .waiting where model.stream.isOpen:
                    ProgressView("Waiting for the first picture")
                case .waiting:
                    notRunning
                case .lost where model.rig.isOnWiFi:
                    ProgressView("Moving to Wi-Fi")
                case .lost where model.rig.isUnplugged:
                    EmptyState(title: "The cable is unplugged", symbol: "cable.connector", line: "Connect the Thunderbolt cable to the spare Mac. This window keeps trying.") {
                        Button("Try again", action: retry)
                    }
                case .lost(let reason):
                    EmptyState(
                        title: reason == nil ? "\(model.rig.title) isn’t answering" : "No picture from \(model.name)",
                        symbol: reason == nil ? "moon.zzz" : "exclamationmark.triangle",
                        line: reason ?? (model.rig.isHere ? model.rig.noAnswer : "Check that it is awake and connected. This window keeps trying.")
                    ) {
                        Button("Try again", action: retry)
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark) // it sits on the black of the screen
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .padding(12)
    }

    /// An app in droidsim. Its window closes when it ends, so this is mostly its start.
    @ViewBuilder private var app: some View {
        if model.run == 0 {
            EmptyState(title: "\(model.name) has ended", symbol: "power", line: "Its logs may say why.") {
                Button("Run again") { if let app = model.app { Task { await model.rig.droidsim?.run(app.file) } } }
            }
        } else if model.stream.status != .streaming {
            ProgressView("Opening \(model.name)")
        }
    }

    /// A real iPhone, which this Mac reaches itself.
    @ViewBuilder private var iPhone: some View {
        switch model.stream.status {
        case .streaming: EmptyView()
        case .connecting: ProgressView("Reaching the \(model.handset)")
        case .waiting:
            VStack(spacing: 12) {
                ProgressView("Waiting for the first picture")
                Text("Unlock the \(model.handset). The first time takes a minute.").font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        case .lost(let reason):
            EmptyState(title: "No picture from the \(model.handset)", symbol: "iphone.slash", line: reason ?? "Check that it is unlocked and near this Mac. This window keeps trying.") {
                Button("Try again", action: retry)
            }
        }
    }

    /// A phone on Wi-Fi: the rig's troubles are not its troubles.
    @ViewBuilder private var wireless: some View {
        switch model.stream.status {
        case .streaming: EmptyView()
        case .connecting: ProgressView("Reaching the phone")
        case .waiting:
            VStack(spacing: 12) {
                ProgressView("Waiting for the first picture")
                Text("Wake the phone if its screen is off.").font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        case .lost(let reason):
            EmptyState(title: "The phone isn’t answering", symbol: "wifi.slash", line: reason ?? "Check that Wireless debugging is on and it is on this Wi-Fi. This window keeps trying.") {
                Button("Try again", action: retry)
            }
        }
    }

    @ViewBuilder private var notRunning: some View {
        if let message = model.rig.message, message.avd == model.avd {
            MessageCard(rig: model.rig, message: message)
        } else if let device = model.device {
            switch device.state {
            case _ where model.rig.busy.contains(model.avd), .booting, .running:
                VStack(spacing: 12) {
                    ProgressView()
                    Text(device.state == .running ? "Opening \(device.name)" : "Booting \(device.name)")
                    if let since = model.rig.startingSince[model.avd] {
                        Text(since, style: .timer).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            case .stopping: ProgressView("Stopping \(device.name)")
            case .off:
                EmptyState(title: "\(device.name) is off", symbol: "power", line: device.detail ?? "It runs on \(model.rig.title).") {
                    if !device.isPhone { Button("Boot") { Task { await model.rig.start(model.avd) } } }
                }
            }
        } else {
            ProgressView("Asking \(model.rig.title)")
        }
    }
}
