import Foundation
import SupersEmuKit

/// Only watch the short window following a library action. A slow server is fine as
/// long as the main queue still responds. All mutable state lives on the timer queue.
final class FreezeMonitor: @unchecked Sendable {
    enum Stage: String { case selection, details, artwork, download, launch }

    static let shared = FreezeMonitor()
    private let queue = DispatchQueue(label: "com.chadillac6.supersemu.freeze-monitor", qos: .utility)
    private let main: DispatchQueue
    private let threshold: TimeInterval
    private let store: FreezeLogStore
    private var timer: DispatchSourceTimer?
    private var lastResponse = DispatchTime.now()
    private var ping: DispatchTime?

    init(main: DispatchQueue = .main, threshold: TimeInterval = 3, store: FreezeLogStore = .init()) {
        self.main = main
        self.threshold = threshold
        self.store = store
    }

    func watch(_ stage: Stage, system: String, online: Bool, downloaded: Bool, consent: UUID?) {
        let started = DispatchTime.now()
        queue.async {
            self.stopTimer()
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            self.lastResponse = started
            timer.schedule(deadline: .now())
            timer.setEventHandler { [weak self] in
                guard let self, self.isStalled(started: started) else { return }
                self.stopTimer()
                #if os(iOS)
                let platform = "iOS"
                #else
                let platform = "macOS"
                #endif
                let bundle = Bundle.main
                let report = FreezeReport(
                    id: UUID(), occurredAt: Date(),
                    appVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
                    build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
                    platform: platform, system: system, stage: stage.rawValue, online: online, downloaded: downloaded)
                try? self.store.save(report, consent: consent)
            }
            self.timer = timer
            timer.resume()
        }
    }

    private func isStalled(started: DispatchTime) -> Bool {
        let now = DispatchTime.now()
        // Measure the gap between UI responses, including the time before the next probe.
        if let ping {
            let deadline = responseDeadline(for: ping)
            if now >= deadline { return true }
            timer?.schedule(deadline: deadline)
            return false
        }
        guard now < started + 30 else {
            stopTimer()
            return false
        }
        let deadline = responseDeadline(for: now)
        ping = now
        timer?.schedule(deadline: deadline)
        main.async { [weak self] in
            let responded = DispatchTime.now()
            // Keep the timeout armed if the UI recovered after the deadline.
            guard let self, responded < deadline else { return }
            self.queue.async {
                guard self.ping == now else { return }
                self.ping = nil
                self.lastResponse = responded
                self.timer?.schedule(deadline: responded + min(0.5, self.threshold / 6))
            }
        }
        return false
    }

    private func responseDeadline(for probe: DispatchTime) -> DispatchTime {
        // A delayed utility timer alone is not evidence that the main queue was blocked.
        max(lastResponse + threshold, probe + threshold / 2)
    }

    func stop() {
        queue.async { self.stopTimer() }
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
        ping = nil
    }
}

/// Reports use the existing Logs list, retention and deletion. The random consent
/// prefix is local only. A fresh opt-in never sends historical or another pairing's logs.
struct FreezeLogStore: Sendable {
    let directory: URL

    init(directory: URL = DiagnosticsLog.defaultDirectory) {
        self.directory = directory
    }

    func save(_ report: FreezeReport, consent: UUID?) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let prefix = consent.map { $0.uuidString + "-" } ?? ""
        let file = directory.appendingPathComponent("Freeze-\(prefix)\(report.id).log")
        try SupersEmuJSON.encoder().encode(report).write(to: file, options: .atomic)
        DiagnosticsLog.retainNewestLogs(in: directory)
    }

    func uploadPending(consent: UUID, send: @Sendable (FreezeReport) async throws -> Void) async throws {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files where file.lastPathComponent.hasPrefix("Freeze-\(consent)-") && file.pathExtension == "log" {
            try Task.checkCancellation()
            guard let data = try? Data(contentsOf: file),
                  let report = try? SupersEmuJSON.decoder().decode(FreezeReport.self, from: data) else { continue }
            try await send(report)
            let local = directory.appendingPathComponent("Freeze-\(report.id).log")
            try FileManager.default.moveItem(at: file, to: local)
        }
    }
}
