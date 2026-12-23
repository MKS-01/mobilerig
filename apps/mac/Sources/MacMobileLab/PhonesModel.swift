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

    /// A phone switched off here: still paired, and left alone until Connect. No serial or address in it.
    struct Off: Codable, Equatable {
        let id: String
        let name: String
        let api: Int?
    }

    private(set) var phones: [WirelessPhone] = []
    private(set) var disconnected: [Off] = UserDefaults.standard.data(forKey: "phonesOff")
        .flatMap { try? JSONDecoder().decode([Off].self, from: $0) } ?? []
    {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(disconnected), forKey: "phonesOff") }
    }
    private(set) var pairing = Pairing.idle

    /// Nothing runs adb on a Mac whose owner never asked for a phone.
    @ObservationIgnored private var isWanted = UserDefaults.standard.bool(forKey: "usesPhones")
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var watchers = 0
    /// All that adb has, so none is asked for its name twice.
    @ObservationIgnored private var seen: [WirelessPhone] = []
    /// Addresses to come back by, in memory only.
    @ObservationIgnored private var addresses: [String: String] = [:]

    var devices: [RigDevice] {
        phones.map { RigDevice(phone: $0.id, name: $0.name, api: $0.api) }
            + disconnected.map { RigDevice(phone: $0.id, name: $0.name, api: $0.api, isConnected: false) }
    }
    func device(_ id: String) -> RigDevice? { devices.first { $0.avd == id } }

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
        guard let adb = Adb.find(), let found = try? await Adb.phones(adb, known: seen), !Task.isCancelled else { return }
        seen = found
        // adb may take a switched-off one back by itself; the app still leaves it alone.
        let on = found.filter { phone in !disconnected.contains { $0.id == phone.id } }
        if on != phones { phones = on }
    }

    func disconnect(_ id: String) async {
        guard let adb = Adb.find(), let phone = phones.first(where: { $0.id == id }) else { return }
        disconnected.append(Off(id: id, name: phone.name, api: phone.api))
        phones.removeAll { $0.id == id }
        addresses[id] = await Adb.disconnect(phone, adb: adb)
    }

    /// Why it did not come back, or nil. Until it does, its row stays to try again.
    func connect(_ id: String) async -> String? {
        guard let adb = Adb.find(), let row = disconnected.first(where: { $0.id == id }) else { return nil }
        func isThere() async -> Bool { (try? await Adb.phones(adb, known: seen))?.contains { $0.id == id } == true }
        var back = await isThere()
        // Where it says it is now first, then where it was.
        for address in [await Adb.address(of: id, adb: adb), addresses[id]] where !back {
            guard let address else { continue }
            await Adb.connect(address, adb: adb)
            back = await isThere()
        }
        guard back else { return "\(row.name) did not come back. Turn Wireless debugging off and on again on it." }
        (disconnected, addresses[id]) = (disconnected.filter { $0.id != id }, nil)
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

    /// Scanning a code is asking for it back, also when its connection then fails.
    private func tookTheCode(_ id: String) {
        disconnected.removeAll { $0.id == id }
        pairing = .connecting
    }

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

extension RigDevice {
    /// In a list of names alone, a phone of this Mac's is told from the rig's of the same model.
    var menuName: String { kind == .wifi ? "\(name) · Wi-Fi" : name }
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
