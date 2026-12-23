import CoreImage.CIFilterBuiltins
import LabPhone
import LabStream
import Observation
import SwiftUI

/// The Android phones this Mac reaches over Wi-Fi itself. The rig has no part in them.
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

    private(set) var phones: [WirelessPhone] = []
    /// Switched off here: still paired, and left alone until Connect is pressed.
    private(set) var disconnected: [WirelessPhone] = []
    private(set) var pairing = Pairing.idle

    /// Nothing runs adb on a Mac whose owner never asked for a phone.
    @ObservationIgnored private var isWanted = UserDefaults.standard.bool(forKey: "usesPhones")
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var watchers = 0
    /// Their ids, which hold no serial, so this can be kept.
    @ObservationIgnored private var off = Set(UserDefaults.standard.stringArray(forKey: "disconnectedPhones") ?? []) {
        didSet { UserDefaults.standard.set(off.sorted(), forKey: "disconnectedPhones") }
    }
    /// Addresses to come back by, in memory only.
    @ObservationIgnored private var addresses: [String: String] = [:]

    var devices: [RigDevice] {
        phones.map { Self.device($0) } + disconnected.map { Self.device($0, isConnected: false) }
    }
    func device(_ id: String) -> RigDevice? { devices.first { $0.avd == id } }

    private static func device(_ phone: WirelessPhone, isConnected: Bool = true) -> RigDevice {
        RigDevice(phone: phone.id, name: phone.name, api: phone.api, isConnected: isConnected)
    }

    init() { if isWanted { poll() } }

    private func poll() {
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                guard let self else { return }
                try? await Task.sleep(for: .seconds(watchers > 0 ? 3 : 30))
            }
        }
    }

    /// Often only for as long as a view that lists the phones is on screen.
    func watch() async {
        watchers += 1
        if isWanted { poll() }
        defer { watchers -= 1 }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }

    /// Kept once a phone has paired: from then on the list is worth asking for.
    private func want() {
        isWanted = true
        UserDefaults.standard.set(true, forKey: "usesPhones")
        poll()
    }

    private func refresh() async {
        guard let adb = Adb.find(), let found = try? await Adb.phones(adb, known: phones + disconnected), !Task.isCancelled
        else { return }
        let on = found.filter { !off.contains($0.id) }
        if on != phones { phones = on }
        // One that was off when the app started shows once adb has it again.
        let new = found.filter { phone in off.contains(phone.id) && !disconnected.contains { $0.id == phone.id } }
        if !new.isEmpty { disconnected += new }
    }

    func disconnect(_ id: String) async {
        guard let adb = Adb.find(), let phone = phones.first(where: { $0.id == id }) else { return }
        off.insert(id)
        phones.removeAll { $0.id == id }
        disconnected.append(phone)
        addresses[id] = await Adb.disconnect(phone, adb: adb)
    }

    /// Why it did not come back, or nil.
    func connect(_ id: String) async -> String? {
        off.remove(id)
        let phone = disconnected.first { $0.id == id }
        disconnected.removeAll { $0.id == id }
        if let adb = Adb.find(), let address = addresses[id] { await Adb.connect(address, adb: adb) }
        await refresh()
        poll()
        if phones.contains(where: { $0.id == id }) { return nil }
        return "\(phone?.name ?? "The phone") did not come back. Turn Wireless debugging off and on again on it."
    }

    /// Shows a code and waits for a phone to scan it. Cancelling the task gives up.
    func pair() async {
        guard let adb = Adb.find() else { return pairing = .noAdb }
        let offer = PhonePairing()
        pairing = .waiting(offer.code)
        do {
            let paired = try await offer.pair(adb: adb) { [weak self] in await self?.tookTheCode() }
            want()
            // Scanning a code is asking for it back.
            off.remove(paired.id)
            disconnected.removeAll { $0.id == paired.id }
            await refresh()
            pairing = .done(paired.id)
        } catch {
            guard !Task.isCancelled else { return }
            // Paired all the same: it may connect by itself a little later.
            if error as? PhonePairing.Problem == .notConnected { want() }
            pairing = .failed((error as? PhonePairing.Problem)?.localizedDescription ?? "adb could not be run.")
        }
    }

    private func tookTheCode() { pairing = .connecting }

    func install(_ apk: URL, on id: String) async -> (ok: Bool, text: String) {
        guard let adb = Adb.find(), let phone = phones.first(where: { $0.id == id }),
            let outcome = try? await Adb.install(apk, on: phone, adb: adb)
        else { return (false, "The phone is not connected") }
        return outcome
    }

    func open(_ appId: String, on id: String) async -> Bool {
        guard let adb = Adb.find(), let phone = phones.first(where: { $0.id == id }) else { return false }
        return await Adb.open(appId, on: phone, adb: adb)
    }
}

/// The code a phone scans to pair, and what to press on the phone.
struct PairPhoneView: View {
    let rig: RigModel
    @State private var attempt = 0
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow

    private var phones: PhonesModel { rig.phones }

    var body: some View {
        VStack(spacing: 18) {
            switch phones.pairing {
            case .idle:
                ProgressView()
            case .noAdb:
                ContentUnavailableView {
                    Label("This Mac has no adb", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Install Android's platform tools, then try again:\nbrew install android-platform-tools")
                        .textSelection(.enabled)
                } actions: {
                    Button("Try again") { attempt += 1 }
                }
            case .waiting(let code):
                QRCode(text: code)
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. On the phone, open Settings › Developer options › Wireless debugging")
                    Text("2. Tap Pair device with QR code, and scan this")
                }
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for the phone").foregroundStyle(.secondary)
                }
                Text("Android 11 or later, on the same Wi-Fi as this Mac.").font(.subheadline).foregroundStyle(.secondary)
            case .connecting:
                ContentUnavailableView {
                    Label("Paired. Connecting", systemImage: "checkmark")
                } description: {
                    Text("If this takes more than a few seconds, turn Wireless debugging off and on again on the phone.")
                } actions: {
                    ProgressView().controlSize(.small)
                }
            case .done(let id):
                ContentUnavailableView {
                    Label("\(phones.device(id)?.name ?? "Your phone") is paired", systemImage: "checkmark")
                } description: {
                    Text("It is listed while Wireless debugging is on. To remove this Mac, forget it on the phone.")
                } actions: {
                    Button("Show the phone") {
                        openWindow(id: "device", value: id)
                        dismissWindow(id: "phone")
                    }
                    Button("Pair another") { attempt += 1 }
                }
            case .failed(let why):
                ContentUnavailableView {
                    Label("Not paired", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(why)
                } actions: {
                    Button("Show a new code") { attempt += 1 }
                }
            }
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .padding(28)
        .frame(width: 380)
        .frame(minHeight: 440)
        .task(id: attempt) { await phones.pair() }
    }
}

/// Black on white in both looks: a phone's camera reads nothing else as well.
private struct QRCode: View {
    let text: String

    var body: some View {
        if let image = Self.image(of: text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: 200, height: 200)
                .padding(14)
                .background(.white, in: .rect(cornerRadius: 14))
                .accessibilityLabel("QR code to scan with the phone")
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

/// Opens the pairing window: a grey button, large enough to be found.
struct PairButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Pair a phone", systemImage: "qrcode") {
            openWindow(id: "phone")
            NSApp.activate()
        }
        .labelStyle(.titleAndIcon)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }
}

/// The phones, under their own heading, with the way to add one.
struct PhoneList: View {
    let rig: RigModel
    var isInPanel = false

    var body: some View {
        let devices = rig.phones.devices
        VStack(alignment: .leading, spacing: isInPanel ? 8 : 12) {
            HStack {
                TabHeading("Phones on Wi-Fi")
                Spacer()
                if !isInPanel, !devices.isEmpty { PairButton() }
            }
            ForEach(devices) { DeviceRow(rig: rig, device: $0, isInPanel: isInPanel) }
            if isInPanel {
                // The panel's whole width.
                PairButton().buttonSizing(.flexible)
            } else if devices.isEmpty {
                ContentUnavailableView {
                    Label("No phones yet", systemImage: "wifi")
                } description: {
                    Text("Pair an Android 11 or later phone on the same Wi-Fi. A paired one shows here while its Wireless debugging is on.")
                } actions: {
                    PairButton()
                }
                .padding(.top, 40)
            }
        }
        .task { await rig.phones.watch() }
    }
}
