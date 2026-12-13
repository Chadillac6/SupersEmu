import CryptoKit
import Network
import SupersEmuKit
import SwiftUI
#if os(iOS)
import AVFoundation
#else
import AppKit
#endif

/// "Connect to your SupersEmu Server": scan the pairing QR (iOS), paste the pairing link (macOS),
/// or type the server address and 6-digit code. The same pairing code is the Phase 2 invite.
struct OnboardingView: View {
    @Environment(ServerSession.self) private var server
    @Environment(\.sceneGeometry) private var sceneGeometry
    let onSkip: (() -> Void)?

    @State private var address = ""
    @State private var code = ""
    @State private var link = ""
    @State private var isPairing = false
    @State private var errorMessage: String?
    @State private var discoveredServers: [DiscoveredServer] = []
    @State private var selectedServer: DiscoveredServer?
    @State private var selectedServerAddress: URL?
    @State private var resolvingServerID: String?
    @State private var fingerprintConfirmationPayload: PairingPayload?
    @State private var fingerprintConfirmationValue: String?
    @State private var showFingerprintConfirmation = false
    @State private var showCodeForm = false
    @State private var pendingRequestMessage: String?
    @State private var requestTask: Task<Void, Never>?
    @State private var requestFlowIdentity: PairingFlowIdentity?
    @State private var isRequestCancelling = false
    @State private var diagnostics = ""
    @State private var copiedDiagnostics = false
    #if os(macOS)
    @State private var localServer = ServerModeModel()
    #endif
    var body: some View {
        ScrollView {
            VStack(spacing: short ? 12 : 22) {
                header
                #if os(iOS)
                codeForm
                DisclosureGroup("Scan a QR code instead") {
                    QRScannerPanel(paused: isPairing) { scanned in Task { await pair(link: scanned) } }
                }
                .disabled(isPairing)
                #else
                if localServer.health != nil {
                    Button("Use This Mac's Server") { Task { await pairWithThisMac() } }
                        .buttonStyle(BrandPrimaryButtonStyle())
                        .disabled(isPairing)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("pair-local-server")
                }
                codeForm
                DisclosureGroup("Use a pairing link instead") { linkForm }
                    .disabled(isPairing)
                #endif
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Brand.Colors.red)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("pairing-error")
                }
                if let pendingRequestMessage {
                    Text(pendingRequestMessage).multilineTextAlignment(.center)
                } else if isPairing {
                    ProgressView("Connecting…")
                }
                if requestFlowIdentity != nil {
                    Button(isRequestCancelling ? "Cancelling…" : "Cancel Request", role: .cancel) {
                        cancelRequestFlow()
                    }
                    .disabled(isRequestCancelling)
                }
                if !diagnostics.isEmpty {
                    Button(copiedDiagnostics ? "Diagnostics Copied" : "Copy Diagnostics") {
                        #if os(iOS)
                        UIPasteboard.general.string = diagnostics
                        #else
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(diagnostics, forType: .string)
                        #endif
                        copiedDiagnostics = true
                    }
                    .buttonStyle(.borderless)
                    .disabled(isPairing)
                }
                if let onSkip {
                    Button("Not now — open the local library", action: onSkip)
                        .buttonStyle(.borderless)
                        .disabled(isPairing)
                        .accessibilityIdentifier("skip-onboarding")
                }
            }
            .frame(maxWidth: 440)
            .padding(short || sceneGeometry.capacity.isNarrow ? 16 : 28)
            .frame(maxWidth: .infinity)
        }
        .task {
            let browser = ServerBrowser()
            for await servers in browser.servers() {
                guard !Task.isCancelled else { return }
                discoveredServers = servers
            }
        }
        #if os(macOS)
        .task {
            await localServer.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await localServer.refresh()
            }
        }
        #endif
        .alert("Verify the server fingerprint", isPresented: $showFingerprintConfirmation) {
            Button("Cancel", role: .cancel) {
                fingerprintConfirmationPayload = nil
                fingerprintConfirmationValue = nil
            }
            Button("The fingerprint matches") {
                guard let payload = fingerprintConfirmationPayload,
                      let fingerprint = fingerprintConfirmationValue else { return }
                fingerprintConfirmationPayload = nil
                fingerprintConfirmationValue = nil
                Task { await completePairing(payload, confirmedCertificateSHA256: fingerprint) }
            }
        } message: {
            Text(fingerprintConfirmationMessage)
        }
        .background(Brand.Colors.paper.ignoresSafeArea())
    }

    private var header: some View {
        let markSize: CGFloat = short ? 32 : 56
        return VStack(spacing: short ? 6 : 10) {
            BrandMark(size: markSize)
            Text("Connect to your SupersEmu Server")
                .font(short ? .title2.bold() : Brand.displayTitle)
                .foregroundStyle(Brand.Colors.ink)
                .multilineTextAlignment(.center)
            Text(instructions).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.top, short ? 0 : 24)
    }

    private var short: Bool { sceneGeometry.capacity.isShort }

    private var instructions: String {
        #if os(iOS)
        "Choose a server on your network or enter its address to request approval. You can also scan a QR code."
        #else
        "Choose a server on your network or enter its address to request approval. You can also use a pairing code or link."
        #endif
    }

    private var linkSteps: Int {
        #if os(macOS)
        1
        #else
        0
        #endif
    }

    private var serversStep: Int { linkSteps + 1 }
    private var addressStep: Int { linkSteps + (discoveredServers.isEmpty ? 0 : 1) + 1 }
    private var codeStep: Int { addressStep + 1 }

    private func stepTitle(_ n: Int, _ title: String) -> String {
        String(format: "%02d %@", n, title)
    }

    #if os(macOS)
    private var linkForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(stepTitle(1, "Pairing link")).font(Brand.eyebrow).tracking(1.2).foregroundStyle(Brand.Colors.ink3)
            HStack {
                TextField("supersemu://pair?d=…", text: $link)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .background(Brand.Colors.surface, in: RoundedRectangle(cornerRadius: Brand.Radii.row))
                    .overlay(RoundedRectangle(cornerRadius: Brand.Radii.row).stroke(Brand.Colors.line, lineWidth: 1))
                    .disabled(isPairing)
                    .accessibilityIdentifier("pairing-link")
                    .onSubmit { Task { await pair(link: link) } }
                Button("Paste") {
                    if let text = NSPasteboard.general.string(forType: .string) { link = text }
                }
                .disabled(isPairing)
                .accessibilityIdentifier("paste-link")
            }
            Button("Connect with Link") { Task { await pair(link: link) } }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(link.isEmpty || isPairing)
                .accessibilityIdentifier("connect-link")
        }
    }
    #endif

    private var codeForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !discoveredServers.isEmpty {
                Text(stepTitle(serversStep, "Servers on your network")).font(Brand.eyebrow).tracking(1.2).foregroundStyle(Brand.Colors.ink3)
                ForEach(discoveredServers) { server in
                    Button {
                        Task { await select(server) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.serverName)
                                Text(server.name).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if resolvingServerID == server.id {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .buttonStyle(BrandSecondaryButtonStyle())
                    .disabled(resolvingServerID != nil || isPairing)
                    .accessibilityIdentifier("discovered-server-\(server.id)")
                }
            }
            Text(stepTitle(addressStep, "Server address")).font(Brand.eyebrow).tracking(1.2).foregroundStyle(Brand.Colors.ink3)
            TextField("mac-mini.local", text: $address)
                .textFieldStyle(.plain)
                .padding(10)
                .background(Brand.Colors.surface, in: RoundedRectangle(cornerRadius: Brand.Radii.row))
                .overlay(RoundedRectangle(cornerRadius: Brand.Radii.row).stroke(Brand.Colors.line, lineWidth: 1))
                .autocorrectionDisabled()
                .disabled(isPairing)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
                .accessibilityIdentifier("server-address")
            Button("Request to Connect") { beginRequestToConnect() }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(address.isEmpty || isPairing || resolvingServerID != nil)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityIdentifier("request-to-connect")
            Button(showCodeForm ? "Hide pairing-code entry" : "Have a pairing code?") {
                showCodeForm.toggle()
            }
            .buttonStyle(.borderless)
            .disabled(isPairing)
            if showCodeForm {
                Text(stepTitle(codeStep, "Pairing code")).font(Brand.eyebrow).tracking(1.2).foregroundStyle(Brand.Colors.ink3).padding(.top, 6)
                TextField("123456", text: $code)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .background(Brand.Colors.surface, in: RoundedRectangle(cornerRadius: Brand.Radii.row))
                    .overlay(RoundedRectangle(cornerRadius: Brand.Radii.row).stroke(Brand.Colors.line, lineWidth: 1))
                    .font(.title3.monospacedDigit())
                    .disabled(isPairing)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .onChange(of: code) { _, new in code = String(new.filter(\.isNumber).prefix(6)) }
                    .accessibilityIdentifier("pairing-code")
                Button("Connect") { Task { await pairWithCode() } }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(address.isEmpty || code.count != 6 || isPairing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityIdentifier("connect-code")
            }
        }
    }

    private func beginRequestToConnect() {
        guard !isPairing, requestFlowIdentity == nil, resolvingServerID == nil else { return }
        guard let endpoint = endpointURL else {
            errorMessage = "Enter a server address or choose one from Servers on your network."
            return
        }
        let identity = PairingFlowIdentity()
        requestFlowIdentity = identity
        isRequestCancelling = false
        isPairing = true
        errorMessage = nil
        requestTask = Task { await requestToConnect(endpoint, identity: identity) }
    }

    private var endpointURL: URL? {
        PairingLinkParser.serverURL(fromAddress: address)
    }

    private func requestToConnect(_ endpoint: URL, identity: PairingFlowIdentity) async {
        defer { finishRequestFlow(identity) }
        do {
            var endpoint = endpoint
            var publicURL: URL?
            var fingerprint: String
            if let candidate = PairingLinkParser.publicURLCandidate(fromAddress: address),
               let health = await publicHealth(at: candidate), let pin = health.certificateSHA256 {
                endpoint = candidate
                publicURL = candidate
                fingerprint = pin
            } else {
                fingerprint = try await server.presentedCertificateSHA256(at: endpoint)
            }
            guard requestFlowIsCurrent(identity), !Task.isCancelled else { return }
            let secretBytes = (0..<32).map { _ in UInt8.random(in: .min ... .max) }
            let secret = secretBytes.hexString
            let claimHash = Hashing.sha256Hex(Data(secretBytes))
            let client = APIClient(baseURL: endpoint, token: nil,
                                   session: PinnedCertificateDelegate.session(
                                    certificateSHA256: fingerprint,
                                    webPKIEndpoints: WebPKIEndpoint.keys(for: publicURL)))
            let created = try await client.createPairRequest(PairRequestCreate(
                deviceName: pairingDeviceName, platform: pairingPlatform, claimHash: claimHash))
            guard requestFlowIsCurrent(identity), !Task.isCancelled else { return }
            let matchCode = PairingMatchCode.compute(certificateSHA256: fingerprint, requestID: created.requestID,
                                                     claimHash: claimHash)
            let discoveredName = selectedServerAddress == endpoint ? selectedServer?.serverName : nil
            let serverName = discoveredName ?? endpoint.host ?? "SupersEmu Server"
            pendingRequestMessage = "Waiting for approval on \(serverName). Check that it shows code \(matchCode)."
            while !Task.isCancelled, requestFlowIsCurrent(identity) {
                do {
                    let claim = try await client.claimPairRequest(id: created.requestID, claimSecret: secret)
                    switch claim {
                    case .pending:
                        guard requestFlowIsCurrent(identity), !Task.isCancelled else { return }
                        try await Task.sleep(for: .seconds(2))
                    case .paired(let response):
                        try await server.pair(
                            response: response, at: endpoint, certificateSHA256: fingerprint, publicURL: publicURL,
                            shouldCommit: {
                                PairingApprovalDisposition.forCurrentOwner(
                                    flowIdentity: identity, currentIdentity: requestFlowIdentity
                                ) == .saveCredential
                            }
                        )
                        return
                    }
                } catch APIClientError.http(status: 403, _) {
                    guard requestFlowIsCurrent(identity), !Task.isCancelled else { return }
                    errorMessage = "This connection request was denied."
                    return
                } catch APIClientError.http(status: 410, _) {
                    guard requestFlowIsCurrent(identity), !Task.isCancelled else { return }
                    errorMessage = "This connection request expired. Start a new request."
                    return
                }
            }
        } catch is CancellationError {
            return
        } catch let error as PairingError {
            if case .approvedResponseFlowLost = error {
                recordDiagnostic(error, endpoint: endpoint, safeDetail: error.localizedDescription)
            } else {
                guard requestFlowIsCurrent(identity), !Task.isCancelled else { return }
                recordDiagnostic(error, endpoint: endpoint)
            }
        } catch {
            guard requestFlowIsCurrent(identity), !Task.isCancelled else { return }
            recordDiagnostic(error, endpoint: endpoint)
        }
    }

    private func cancelRequestFlow() {
        guard requestFlowIdentity != nil, !isRequestCancelling else { return }
        isRequestCancelling = true
        requestTask?.cancel()
    }

    private func requestFlowIsCurrent(_ identity: PairingFlowIdentity) -> Bool {
        identity.matches(current: requestFlowIdentity)
    }

    private func finishRequestFlow(_ identity: PairingFlowIdentity) {
        guard requestFlowIsCurrent(identity) else { return }
        requestFlowIdentity = nil
        isRequestCancelling = false
        pendingRequestMessage = nil
        requestTask = nil
        isPairing = false
    }

    private var pairingDeviceName: String {
        #if os(iOS)
        UIDevice.current.name
        #else
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        #endif
    }

    private var pairingPlatform: String {
        #if os(iOS)
        "iOS"
        #else
        "macOS"
        #endif
    }

    private func recordDiagnostic(
        _ error: Error,
        endpoint: URL?,
        endpointDescription: String? = nil,
        safeDetail: String? = nil
    ) {
        let diagnosis = ConnectionDiagnosis.from(error: error)
        errorMessage = diagnosis.message
        let nsError = error as NSError
        let httpStatus: String
        if let clientError = error as? APIClientError, case .http(let status, _) = clientError {
            httpStatus = "\(status)"
        } else {
            httpStatus = "none"
        }
        let info = Bundle.main.infoDictionary ?? [:]
        let safeEndpoint: String
        let discoverySource: String
        if let endpoint {
            var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
            components?.user = nil
            components?.password = nil
            components?.path = ""
            components?.query = nil
            components?.fragment = nil
            safeEndpoint = components?.string ?? "\(endpoint.scheme ?? "https")://\(endpoint.host ?? "unknown")"
            discoverySource = selectedServerAddress == endpoint ? "Bonjour" : "manual"
        } else {
            safeEndpoint = endpointDescription ?? "unknown"
            discoverySource = endpointDescription?.hasPrefix("bonjour ") == true ? "Bonjour" : "unknown"
        }
        diagnostics = """
        timestamp: \(ISO8601DateFormatter().string(from: Date()))
        app: \(info["CFBundleShortVersionString"] ?? "unknown") (\(info["CFBundleVersion"] ?? "unknown"))
        endpoint: \(safeEndpoint)
        discovery source: \(discoverySource)
        diagnosis: \(diagnosis)
        error: \(nsError.domain) \(nsError.code)
        HTTP status: \(httpStatus)
        detail: \(safeDetail ?? "none")
        """
    }

    private func pair(link: String) async {
        guard !isPairing else { return }
        guard let payload = PairingLinkParser.payload(fromLink: link) else {
            errorMessage = "That isn't a SupersEmu pairing link."
            return
        }
        await pair(payload)
    }

    private func pairWithCode() async {
        guard !isPairing, resolvingServerID == nil else { return }
        if let selectedServer, let selectedServerAddress, address == selectedServerAddress.absoluteString {
            await pair(selectedServer.pairingPayload(at: selectedServerAddress, code: code))
            return
        }
        if let publicURL = PairingLinkParser.publicURLCandidate(fromAddress: address),
           let health = await publicHealth(at: publicURL), let fingerprint = health.certificateSHA256 {
            await pair(PairingPayload(serverName: health.serverName, urls: [], certificateSHA256: fingerprint,
                                      code: code, publicURL: publicURL))
            return
        }
        guard let payload = PairingLinkParser.payload(address: address, code: code) else {
            errorMessage = "Enter the server address and the 6-digit code."
            return
        }
        await pair(payload)
    }

    private func publicHealth(at url: URL) async -> HealthResponse? {
        let session = PinnedCertificateDelegate.session(certificateSHA256: nil,
                                                        webPKIEndpoints: WebPKIEndpoint.keys(for: url))
        defer { session.finishTasksAndInvalidate() }
        return try? await APIClient(baseURL: url, token: nil, session: session).health()
    }

    private func select(_ server: DiscoveredServer) async {
        guard !isPairing else { return }
        resolvingServerID = server.id
        errorMessage = nil
        defer { resolvingServerID = nil }
        do {
            let resolvedAddress = try await ServerBrowser.resolve(server)
            selectedServer = server
            selectedServerAddress = resolvedAddress
            address = resolvedAddress.absoluteString
        } catch {
            recordDiagnostic(error, endpoint: nil, endpointDescription: "bonjour \"\(server.name)\"")
            #if os(iOS)
            if isLocalNetworkPolicyError(error) {
                errorMessage = """
                Couldn't find the address of "\(server.serverName)". On iPhone or iPad, check Settings > Privacy & Security > Local Network is on for SupersEmu, then try again, or scan the server's QR code.
                """
            }
            #endif
        }
    }

    #if os(macOS)
    private func pairWithThisMac() async {
        guard !isPairing else { return }
        isPairing = true
        errorMessage = nil
        defer { isPairing = false }
        await localServer.refresh()
        if localServer.health == nil {
            for candidate in [ServerModeModel.Source.daemon, .session] where candidate != localServer.source {
                localServer.source = candidate
                await localServer.refresh()
                if localServer.health != nil { break }
            }
        }
        guard localServer.health != nil else {
            address = localServer.localURL.absoluteString
            errorMessage = "No local server is running. Start one in Server Mode, or enter another server address below."
            return
        }
        guard let pin = localServer.certificateSHA256 else {
            address = localServer.localURL.absoluteString
            errorMessage = "This Mac's server certificate is unavailable. Enter a pairing code below instead."
            return
        }
        do {
            let client = try LocalServerAdminClient.make(
                dataDirectory: localServer.dataDirectory,
                serverURL: localServer.localURL,
                certificateSHA256: pin,
                timeout: 15
            )
            let pairing = try await client.createPairingCode()
            let payload = PairingPayload(
                serverName: pairing.payload.serverName,
                urls: [localServer.localURL],
                certificateSHA256: pin,
                code: pairing.code
            )
            try await server.pair(payload)
        } catch {
            address = localServer.localURL.absoluteString
            if String(describing: error).contains("admin.token") {
                errorMessage = "Couldn't read this Mac's admin token. You can still enter a pairing code below."
            } else {
                recordDiagnostic(error, endpoint: localServer.localURL)
            }
        }
    }
    #endif

    private func pair(_ payload: PairingPayload) async {
        guard !isPairing else { return }
        if payload.certificateSHA256 == nil,
           let url = payload.urls.first(where: { $0.scheme?.lowercased() == "https" }) {
            isPairing = true
            errorMessage = nil
            do {
                let fingerprint = try await server.presentedCertificateSHA256(at: url)
                fingerprintConfirmationPayload = payload
                fingerprintConfirmationValue = fingerprint
                showFingerprintConfirmation = true
            } catch {
                recordDiagnostic(error, endpoint: url)
            }
            isPairing = false
            return
        }
        await completePairing(payload)
    }

    private var fingerprintConfirmationMessage: String {
        guard let fingerprint = fingerprintConfirmationValue,
              let short = PairingFingerprint.short(certificateSHA256: fingerprint) else {
            return "The server's certificate fingerprint is unavailable."
        }
        return "Compare this with the fingerprint shown in Server Mode. Server fingerprint: \(short). The pairing code is sent only after you confirm."
    }

    private func completePairing(_ payload: PairingPayload, confirmedCertificateSHA256: String? = nil) async {
        guard !isPairing else { return }
        isPairing = true
        errorMessage = nil
        defer { isPairing = false }
        do {
            try await server.pair(payload, confirmedCertificateSHA256: confirmedCertificateSHA256)
        } catch {
            recordDiagnostic(error, endpoint: payload.urls.first)
        }
    }

    #if os(iOS)
    private func isLocalNetworkPolicyError(_ error: Error) -> Bool {
        guard let networkError = error as? NWError else { return false }
        if case .dns(let code) = networkError, Int(code) == -65_570 { return true }
        let description = "\(networkError) \(networkError.localizedDescription)".lowercased()
        return description.contains("local network") || description.contains("policy")
    }
    #endif
}

#if os(iOS)
struct QRScannerPanel: View {
    @Environment(\.sceneGeometry) private var sceneGeometry
    let paused: Bool
    let onScan: (String) -> Void
    @State private var authorization = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        Group {
            if AVCaptureDevice.default(for: .video) == nil {
                unavailable("No camera available on this device. Use Enter Code instead.")
            } else if authorization == .authorized {
                QRScannerView(paused: paused, onScan: onScan)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: sceneGeometry.capacity.isShort ? 160 : .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.4), lineWidth: 2))
            } else if authorization == .notDetermined {
                Color.clear.frame(height: 1).task {
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                    authorization = AVCaptureDevice.authorizationStatus(for: .video)
                }
            } else {
                unavailable("Camera access is off. Allow it in Settings, or use Enter Code.")
            }
        }
        .accessibilityIdentifier("qr-scanner")
    }

    private func unavailable(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "qrcode.viewfinder").font(.system(size: 48)).foregroundStyle(.secondary)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: sceneGeometry.capacity.isShort ? 112 : 220)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 18))
    }
}

struct QRScannerView: UIViewRepresentable {
    let paused: Bool
    let onScan: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        let session = context.coordinator.session
        if let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            if session.canAddOutput(output) {
                session.addOutput(output)
                output.setMetadataObjectsDelegate(context.coordinator, queue: .main)
                output.metadataObjectTypes = [.qr]
            }
        }
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        context.coordinator.setPaused(paused)
    }

    static func dismantleUIView(_ uiView: PreviewView, coordinator: Coordinator) {
        let session = coordinator.session
        DispatchQueue.global(qos: .userInitiated).async { session.stopRunning() }
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        let onScan: (String) -> Void
        private var lastValue: String?
        private var lastScan = Date.distantPast
        private var paused = false

        /// No scans are delivered while a pairing request is in flight; after a failure the same
        /// code can retry once the 3 s grace period has passed.
        func setPaused(_ value: Bool) {
            if paused, !value { lastScan = Date() }
            paused = value
        }

        init(onScan: @escaping (String) -> Void) { self.onScan = onScan }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard let value = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue,
                  value.hasPrefix("supersemu://"), !paused else { return }
            if value == lastValue, Date().timeIntervalSince(lastScan) < 3 { return }
            lastValue = value
            lastScan = Date()
            onScan(value)
        }
    }
}
#endif
