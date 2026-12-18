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
            Spacer()
        }
        .padding()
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
