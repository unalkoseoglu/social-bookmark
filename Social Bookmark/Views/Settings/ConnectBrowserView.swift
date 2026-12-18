import SwiftUI
import AVFoundation

/// Settings → Connect Browser: scans the QR code shown by the browser extension, then asks for approval.
struct ConnectBrowserView: View {
    @State private var request: BrowserPairingRequest?
    @State private var cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var invalidCode = false

    private let lm = LanguageManager.shared

    var body: some View {
        Group {
            if let request {
                BrowserPairingApprovalView(request: request, onScanAgain: { self.request = nil })
            } else {
                scanner
            }
        }
        .navigationTitle(lm.localized("browser_pair.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if cameraStatus == .notDetermined {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                cameraStatus = granted ? .authorized : .denied
            }
        }
    }

    @ViewBuilder
    private var scanner: some View {
        ScrollView {
            VStack(spacing: 20) {
                scannerContent
                ConnectedBrowsersSection()
                    .padding(.top, 12)
            }
            .padding()
        }
    }

    @ViewBuilder
    private var scannerContent: some View {
        VStack(spacing: 20) {
            if cameraStatus == .authorized {
                QRScannerView { value in
                    if let parsed = BrowserPairingRequest(string: value) {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        request = parsed
                    } else {
                        invalidCode = true
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.6), lineWidth: 2).padding(36))
            } else if cameraStatus == .notDetermined {
                ProgressView().frame(maxWidth: .infinity, minHeight: 240)
            } else {
                ContentUnavailableView {
                    Label(lm.localized("browser_pair.camera_denied"), systemImage: "camera.fill")
                } actions: {
                    Button(lm.localized("browser_pair.open_settings")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }

            Label(lm.localized("browser_pair.scan_hint"), systemImage: "laptopcomputer.and.iphone")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if invalidCode {
                Text(lm.localized("browser_pair.invalid_qr"))
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }
}

/// Browsers signed in with this account; each can be signed out from here.
struct ConnectedBrowsersSection: View {
    @State private var browsers: [ConnectedBrowser] = []
    @State private var loaded = false
    @State private var failed = false
    @State private var removing: ConnectedBrowser?
    @State private var removingID: Int?

    private let lm = LanguageManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(lm.localized("browser_pair.connected.title"))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                } else if failed {
                    Button(lm.localized("common.retry")) { Task { await load() } }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                } else if browsers.isEmpty {
                    Text(lm.localized("browser_pair.connected.empty"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                } else {
                    ForEach(browsers) { browser in
                        row(browser)
                        if browser.id != browsers.last?.id {
                            Divider().padding(.leading, 60)
                        }
                    }
                }
            }
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            Text(lm.localized("browser_pair.connected.footer"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
        .task { await load() }
        .confirmationDialog(
            lm.localized("browser_pair.connected.remove_title"),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { browser in
            Button(lm.localized("browser_pair.connected.remove"), role: .destructive) {
                Task { await remove(browser) }
            }
            Button(lm.localized("common.cancel"), role: .cancel) {}
        } message: { browser in
            Text(String(format: lm.localized("browser_pair.connected.remove_message %@"), browser.name))
        }
    }

    private func row(_ browser: ConnectedBrowser) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "laptopcomputer")
                .font(.system(size: 18, weight: .medium))
                .frame(width: 34, height: 34)
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(browser.name).font(.body.weight(.medium)).lineLimit(1)
                Text(subtitle(for: browser)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if removingID == browser.id {
                ProgressView()
            } else {
                Button(lm.localized("browser_pair.connected.remove")) { removing = browser }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.red)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func subtitle(for browser: ConnectedBrowser) -> String {
        guard let date = browser.lastUsedAt ?? browser.connectedAt else { return "" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.locale = lm.currentLanguage.locale
        let relative = formatter.localizedString(for: min(date, Date()), relativeTo: Date())
        let key = browser.lastUsedAt != nil ? "browser_pair.connected.last_used %@" : "browser_pair.connected.connected_at %@"
        return String(format: lm.localized(key), relative)
    }

    private func load() async {
        do {
            browsers = try await BrowserPairingService.connectedBrowsers()
            failed = false
        } catch {
            failed = true
        }
        loaded = true
    }

    private func remove(_ browser: ConnectedBrowser) async {
        removingID = browser.id
        defer { removingID = nil }
        do {
            try await BrowserPairingService.removeBrowser(id: browser.id)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation { browsers.removeAll { $0.id == browser.id } }
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }
}

/// Shows which browser is asking to sign in and approves it. Used by Settings and by pairing links.
struct BrowserPairingApprovalView: View {
    let request: BrowserPairingRequest
    var onScanAgain: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    @State private var info: BrowserPairingInfo?
    @State private var hasKey = false
    @State private var includeKey = true
    @State private var working = false
    @State private var done = false
    @State private var error: BrowserPairingError?

    private let lm = LanguageManager.shared

    var body: some View {
        List {
            if done {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(.green)
                        Text(lm.localized("browser_pair.done_title")).font(.title3.bold())
                        Text(lm.localized("browser_pair.done_message")).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
            } else if let error {
                Section {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    if let onScanAgain, error != .notSignedIn {
                        Button(lm.localized("browser_pair.scan_again"), action: onScanAgain)
                    }
                }
            } else if let info {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "laptopcomputer").font(.system(size: 48)).foregroundStyle(.tint)
                        Text(info.deviceName).font(.title3.bold())
                        Text(lm.localized("browser_pair.confirm_message"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }

                if hasKey {
                    Section {
                        Toggle(lm.localized("browser_pair.include_key"), isOn: $includeKey)
                    } footer: {
                        Text(lm.localized("browser_pair.include_key_footer"))
                    }
                }

                Section {
                    Button {
                        Task { await approve() }
                    } label: {
                        HStack {
                            Spacer()
                            if working { ProgressView() } else { Text(lm.localized("browser_pair.approve")).bold() }
                            Spacer()
                        }
                    }
                    .disabled(working)

                    Button(lm.localized("common.cancel"), role: .cancel) { dismiss() }
                        .frame(maxWidth: .infinity)
                }
            } else {
                Section { HStack { Spacer(); ProgressView(); Spacer() } }
            }
        }
        .task(id: request.id) { await load() }
    }

    private func load() async {
        error = nil
        hasKey = EncryptionService.shared.loadExistingKey() != nil
        do { info = try await BrowserPairingService.fetchInfo(for: request) }
        catch { self.error = Self.map(error) }
    }

    private func approve() async {
        working = true
        defer { working = false }
        do {
            try await BrowserPairingService.approve(request, includeEncryptionKey: includeKey)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            done = true
        } catch {
            self.error = Self.map(error)
        }
    }

    private static func map(_ error: Error) -> BrowserPairingError {
        (error as? BrowserPairingError) ?? .server(error.localizedDescription)
    }
}

/// Sheet opened from a pairing link (socialbookmark://pair?...).
struct BrowserPairingSheet: View {
    let request: BrowserPairingRequest
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            BrowserPairingApprovalView(request: request)
                .navigationTitle(LanguageManager.shared.localized("browser_pair.title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(LanguageManager.shared.localized("common.done")) { dismiss() }
                    }
                }
        }
    }
}

// MARK: - Camera QR scanner

struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController()
        controller.onCode = onCode
        return controller
    }

    func updateUIViewController(_ controller: ScannerController, context: Context) {
        controller.onCode = onCode
    }

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: ((String) -> Void)?
        private let session = AVCaptureSession()
        private var preview: AVCaptureVideoPreviewLayer?
        private var lastValue: String?
        private var lastValueAt = Date.distantPast

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return }
            session.addInput(input)

            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]

            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            view.layer.addSublayer(layer)
            preview = layer
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            preview?.frame = view.bounds
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            let session = session
            DispatchQueue.global(qos: .userInitiated).async { if !session.isRunning { session.startRunning() } }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            let session = session
            DispatchQueue.global(qos: .userInitiated).async { if session.isRunning { session.stopRunning() } }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard let value = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            // The same code stays in view for many frames: report it once every couple of seconds.
            if value == lastValue, Date().timeIntervalSince(lastValueAt) < 2 { return }
            lastValue = value
            lastValueAt = Date()
            onCode?(value)
        }
    }
}
