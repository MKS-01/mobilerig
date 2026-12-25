import CoreImage.CIFilterBuiltins
import MobileRigPhone
import MobileRigSetup
import MobileRigStream
import Observation
import SwiftUI

/// The phones this Mac reaches itself: Android over Wi-Fi, and real iPhones. The rig has no part in them.
@Observable
final class PhonesModel {
    enum Pairing: Equatable {
        case idle
        case noAdb
        /// The text the QR code holds.
        case waiting(String)
        /// The phone took the code; its connection is not there yet.
        case connecting
        case done(String)
        case failed(String)
    }

    /// A phone switched off here: still paired, and left alone until Connect. No serial or address in it.
    struct Off: Codable, Equatable {
        let id: String
        let name: String
        let api: Int?
    }

    private(set) var phones: [WirelessPhone] = []
    private(set) var iPhones: [IPhone] = []
    /// Until the first answer, an empty list is not yet "no phones".
    private(set) var hasLooked = false
    private(set) var disconnected: [Off] = UserDefaults.standard.data(forKey: "phonesOff")
        .flatMap { try? JSONDecoder().decode([Off].self, from: $0) } ?? []
    {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(disconnected), forKey: "phonesOff") }
    }
    private(set) var pairing = Pairing.idle

    @ObservationIgnored private var isWanted = UserDefaults.standard.bool(forKey: "usesPhones")
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var watchers = 0
    /// All that adb has, so none is asked for its name twice.
    @ObservationIgnored private var seen: [WirelessPhone] = []
    /// Once one has been paired, the list is worth asking for also with no view open.
    @ObservationIgnored private var hasIPhone = UserDefaults.standard.bool(forKey: "usesIPhones")

    var devices: [RigDevice] {
        phones.map { RigDevice(phone: $0.id, name: $0.name, api: $0.api) }
            + disconnected.map { RigDevice(phone: $0.id, name: $0.name, api: $0.api, isConnected: false) }
            + iPhones.map { RigDevice(iPhone: $0.id, name: $0.name, os: $0.os, problem: $0.problem) }
    }
    /// What an AI agent is told is here: models and versions only.
    var runPrompt: String {
        AIPrompt.run(on: devices.filter { $0.state == .running }.map { "\($0.name), \($0.system)" })
    }
    func device(_ id: String) -> RigDevice? { devices.first { $0.avd == id } }

    init() { if isWanted || hasIPhone { poll() } }

    private func poll() {
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                guard let self else { return }
                // Nothing to ask for: looking stops with the last view that lists phones.
                if watchers == 0, !isWanted, !hasIPhone { return }
                try? await Task.sleep(for: .seconds(watchers > 0 ? 3 : 30))
            }
        }
    }

    /// Often only for as long as a view that lists the phones is on screen.
    func watch() async {
        watchers += 1
        poll()
        defer { watchers -= 1 }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }

    /// Kept once a phone has paired: from then on the list is worth asking for.
    private func want() {
        isWanted = true
        UserDefaults.standard.set(true, forKey: "usesPhones")
        poll()
    }

    func refresh() async {
        async let android: Void = refreshAndroid()
        async let apple: Void = refreshIPhones()
        _ = await (android, apple)
        if !Task.isCancelled { hasLooked = true }
    }

    /// Apple's own tool, and only on a Mac with Xcode. Simulators are not listed.
    private func refreshIPhones() async {
        guard IPhoneEngine.bundled != nil, let tool = Devicectl.find(), let found = try? await Devicectl.iPhones(tool), !Task.isCancelled else { return }
        if found != iPhones { iPhones = found }
        if !found.isEmpty, !hasIPhone {
            hasIPhone = true
            UserDefaults.standard.set(true, forKey: "usesIPhones")
        }
    }

    private func refreshAndroid() async {
        // Nothing runs adb on a Mac whose owner never asked for an Android phone.
        guard isWanted, let adb = Adb.find(), let found = try? await Adb.phones(adb, known: seen), !Task.isCancelled else { return }
        seen = found
        // adb may take a switched-off one back by itself; the app still leaves it alone.
        let on = found.filter { phone in !disconnected.contains { $0.id == phone.id } }
        if on != phones { phones = on }
    }

    func disconnect(_ id: String) async {
        guard let adb = Adb.find(), let phone = phones.first(where: { $0.id == id }) else { return }
        disconnected.append(Off(id: id, name: phone.name, api: phone.api))
        phones.removeAll { $0.id == id }
        await Adb.disconnect(phone, adb: adb)
    }

    /// Takes a switched-off phone off the list; it stays paired, and shows again if it connects.
    func forget(_ id: String) { disconnected.removeAll { $0.id == id } }

    /// Why it did not come back, or nil. Until it does, its row stays to try again.
    func connect(_ id: String) async -> String? {
        guard let row = disconnected.first(where: { $0.id == id }) else { return nil }
        guard let adb = Adb.find() else { return "This Mac has no adb." }
        func isThere() async -> Bool { (try? await Adb.phones(adb, known: seen))?.contains { $0.id == id } == true }
        var back = await isThere()
        if !back, let address = await Adb.address(of: id, adb: adb) {
            await Adb.connect(address, adb: adb)
            back = await isThere()
        }
        guard back else { return "\(row.name) did not come back. Turn Wireless debugging off and on again on it." }
        forget(id)
        await refresh()
        poll()
        return nil
    }

    /// Shows a code and waits for a phone to scan it. Cancelling the task gives up.
    func pair() async {
        guard let adb = Adb.find() else { return pairing = .noAdb }
        let offer = PhonePairing()
        pairing = .waiting(offer.code)
        do {
            let paired = try await offer.pair(adb: adb) { [weak self] id in await self?.tookTheCode(id) }
            want()
            await refresh()
            pairing = .done(paired.id)
        } catch {
            guard !Task.isCancelled else { return }
            // Paired all the same: it may connect by itself a little later.
            if error as? PhonePairing.Problem == .notConnected { want() }
            pairing = .failed((error as? PhonePairing.Problem)?.localizedDescription ?? "adb could not be run.")
        }
    }

    /// Scanning a code is asking for it back, also when it connects only a little later.
    private func tookTheCode(_ id: String) {
        forget(id)
        pairing = .connecting
    }

    func install(iPhoneApp app: URL, on id: String) async -> (ok: Bool, text: String) {
        guard let tool = Devicectl.find(), let phone = iPhones.first(where: { $0.id == id }),
            let outcome = try? await Devicectl.install(app, on: phone, tool: tool)
        else { return (false, "The iPhone is not connected") }
        return outcome
    }

    func install(_ apk: URL, on id: String) async -> (ok: Bool, text: String) {
        guard let adb = Adb.find(), let phone = phones.first(where: { $0.id == id }),
            let outcome = try? await Adb.install(apk, on: phone, adb: adb)
        else { return (false, "The phone is not connected") }
        return outcome
    }

    func setAppearance(isDark: Bool, on id: String) async -> Bool {
        if let phone = iPhones.first(where: { $0.id == id }), let tool = Devicectl.find() {
            return (try? await Devicectl.setAppearance(isDark: isDark, on: phone, tool: tool)) == true
        }
        guard let adb = Adb.find(), let phone = phones.first(where: { $0.id == id }) else { return false }
        return await Adb.setAppearance(isDark: isDark, on: phone, adb: adb)
    }

    /// Opens an installed app, on either kind of phone.
    func launch(_ appId: String, on id: String) async -> Bool {
        if let phone = iPhones.first(where: { $0.id == id }), let tool = Devicectl.find() {
            return (try? await Devicectl.launch(appId, on: phone, tool: tool)) == true
        }
        return await open(appId, on: id)
    }

    func open(_ appId: String, on id: String) async -> Bool {
        guard let adb = Adb.find(), let phone = phones.first(where: { $0.id == id }) else { return false }
        return await Adb.open(appId, on: phone, adb: adb)
    }
}

/// The code a phone scans to pair, and what to press on the phone.
struct PairPhonePage: View {
    let rig: RigModel
    let back: () -> Void
    @State private var attempt = 0
    @Environment(\.openWindow) private var openWindow

    private var phones: PhonesModel { rig.phones }

    var body: some View {
        PanelPage(title: "Pair an Android phone", detail: "Stays open while you pick up the phone", back: back) {
            switch phones.pairing {
            case .idle: ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            case .noAdb:
                PanelSign(
                    title: "This Mac has no adb", line: "Install Android’s platform tools, then try again:\nbrew install android-platform-tools",
                    symbol: "exclamationmark.triangle")
            case .waiting(let code):
                QRCode(text: code).frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. On the phone, open Settings › Developer options › Wireless debugging")
                    Text("2. Tap Pair device with QR code, and scan this")
                    Text("Android 11 or later, on the same Wi-Fi as this Mac.").font(.subheadline).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            case .connecting:
                PanelSign(
                    title: "Paired. Connecting",
                    line: "If this takes more than a few seconds, turn Wireless debugging off and on again on the phone.", symbol: "checkmark", colour: .green)
            case .done(let id):
                PanelSign(
                    title: "\(phones.device(id)?.name ?? "Your phone") is paired",
                    line: "It is listed while Wireless debugging is on. To remove this Mac, forget it on the phone.", symbol: "checkmark", colour: .green)
            case .failed(let why): PanelSign(title: "Not paired", line: why, symbol: "exclamationmark.triangle")
            }
        } foot: {
            switch phones.pairing {
            case .idle: EmptyView()
            case .noAdb: Button("Try again") { attempt += 1 }
            case .waiting, .connecting:
                ProgressView().controlSize(.small)
                Text("Waiting for the phone").foregroundStyle(.secondary)
            case .done(let id):
                Button("Pair another") { attempt += 1 }
                Spacer()
                Button("Show the phone") {
                    back()
                    openWindow(id: "device", value: id)
                    NSApp.activate()
                }
            case .failed: Button("Show a new code") { attempt += 1 }
            }
        }
        .holdsPanel()
        .task(id: attempt) { await phones.pair() }
    }
}

/// Black on white in both looks: a phone's camera reads nothing else as well.
private struct QRCode: View {
    let text: String

    var body: some View {
        if let image = Self.image(of: text) {
            Image(image, scale: 1, label: Text("QR code to scan with the phone"))
                .interpolation(.none)
                .resizable()
                .frame(width: 200, height: 200)
                .padding(14)
                .background(.white, in: .rect(cornerRadius: 14))
        }
    }

    private static func image(of text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        // Made large here, so no scaling on the way to the screen can soften its edges.
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 16, y: 16)) else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

extension RigDevice {
    /// In a list of names alone, a phone of this Mac's is told from the rig's of the same model.
    var menuName: String { kind == .wifi ? "\(name) · Wi-Fi" : kind == .iphone ? "\(name) · real device" : name }
}

/// Apple's own place to pair a real iPhone, over Wi-Fi or a cable. It comes with Xcode 27.
enum DeviceHub {
    static var app: URL? {
        IPhoneEngine.bundled == nil ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Devices")
    }

    static func open() {
        guard let app else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}

/// The two ways to pair: grey buttons, large enough to be found.
struct PairButtons: View {
    @Environment(Panel.self) private var panel

    var body: some View {
        HStack(spacing: 8) {
            Button("Pair Android", systemImage: "qrcode") { panel.page = .phone }
            if DeviceHub.app != nil {
                Button("Pair iPhone", systemImage: "iphone", action: DeviceHub.open)
                    .help("In Device Hub: Add, then Pair Nearby Device")
            }
        }
        .labelStyle(.titleAndIcon)
        .buttonBorderShape(.capsule)
        .buttonSizing(.flexible)
        .controlSize(.large)
    }
}

/// This Mac's own phones, or how to get one.
struct PhoneList: View {
    let rig: RigModel

    var body: some View {
        let devices = rig.phones.devices
        VStack(alignment: .leading, spacing: 8) {
            TabHeading(devices.isEmpty && rig.phones.hasLooked ? "No phones yet" : "Your phones")
            ForEach(devices) { DeviceRow(rig: rig, device: $0) }
            if devices.isEmpty {
                if rig.phones.hasLooked {
                    Text(NoPhones.line).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    PairButtons()
                } else {
                    ProgressView("Looking for phones").controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
