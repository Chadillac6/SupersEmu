import Foundation
import Observation
import SupersEmuKit

@MainActor @Observable
final class FreezeSharing {
    private static let key = "diagnostics.freezeSharing"
    private var pairing: [String: String] = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    @ObservationIgnored private var upload: Task<Void, Never>?

    func consent(for deviceID: String?) -> UUID? {
        guard let deviceID, let value = pairing[deviceID] else { return nil }
        return UUID(uuidString: value)
    }

    func setEnabled(_ enabled: Bool, deviceID: String?) {
        upload?.cancel()
        upload = nil
        if enabled, let deviceID {
            pairing = [deviceID: UUID().uuidString]
        } else {
            pairing = [:]
        }
        UserDefaults.standard.set(pairing, forKey: Self.key)
        FreezeMonitor.shared.stop()
    }

    func flush(using server: ServerSession) {
        guard upload == nil, let consent = consent(for: server.credential?.deviceID),
              server.isOnline, let client = server.client() else { return }
        upload = Task {
            defer { if !Task.isCancelled { upload = nil } }
            // An offline or older server can be retried on the next successful refresh.
            try? await FreezeLogStore().uploadPending(consent: consent) { report in
                try await client.uploadFreezeReport(report)
            }
        }
    }
}

extension ServerSession {
    func watchForFreeze(_ stage: FreezeMonitor.Stage, system: String?, downloaded: Bool) {
        let consent = freezeSharing.consent(for: credential?.deviceID)
        guard consent != nil || DiagnosticsSettings.recordLogs else { return }
        FreezeMonitor.shared.watch(stage, system: system ?? "unknown", online: isOnline,
                                   downloaded: downloaded, consent: consent)
    }
}
