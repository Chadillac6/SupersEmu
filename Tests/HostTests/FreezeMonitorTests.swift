import Foundation
import SupersEmuKit
import XCTest

final class FreezeMonitorTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: FreezeLogStore { FreezeLogStore(directory: directory) }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testBlockedInterfacePersistsLastStageOnceBeforeRecovery() async throws {
        let ui = DispatchQueue(label: "test.blocked-ui")
        ui.suspend()
        defer { ui.resume() }
        let monitor = FreezeMonitor(main: ui, threshold: 0.1, store: store)
        monitor.watch(.selection, system: "n64", online: true, downloaded: false, consent: nil)
        monitor.watch(.details, system: "n64", online: true, downloaded: false, consent: nil)
        try await Task.sleep(for: .seconds(1.2))
        let files = DiagnosticsLog.files(in: directory)
        XCTAssertEqual(files.count, 1)
        let url = try XCTUnwrap(files.first?.url)
        let report = try SupersEmuJSON.decoder().decode(FreezeReport.self, from: Data(contentsOf: url))
        XCTAssertEqual(report.stage, "details")
        XCTAssertEqual(report.system, "n64")
        XCTAssertTrue(report.online)
        XCTAssertFalse(report.downloaded)
    }

    func testStallStartingBetweenProbesSurvivesRecovery() async throws {
        let ui = DispatchQueue(label: "test.between-probes")
        let monitor = FreezeMonitor(main: ui, threshold: 1, store: store)
        monitor.watch(.download, system: "snes", online: true, downloaded: false, consent: nil)
        try await Task.sleep(for: .milliseconds(50))
        do {
            ui.suspend()
            defer { ui.resume() }
            try await Task.sleep(for: .milliseconds(1030))
        }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(DiagnosticsLog.files(in: directory).count, 1)
    }

    func testResponsiveInterfaceAndSuspendedAppDoNotReport() async throws {
        let ui = DispatchQueue(label: "test.ui")
        let monitor = FreezeMonitor(main: ui, threshold: 0.5, store: store)
        monitor.watch(.artwork, system: "snes", online: false, downloaded: true, consent: nil)
        try await Task.sleep(for: .milliseconds(700))
        ui.suspend()
        defer { ui.resume() }
        monitor.watch(.download, system: "snes", online: true, downloaded: false, consent: nil)
        monitor.stop()
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(DiagnosticsLog.files(in: directory).isEmpty)
    }

    func testRetryAfterRelaunchOnlySendsNewReportsFromSameOptIn() async throws {
        let consent = UUID()
        func report() -> FreezeReport {
            FreezeReport(id: UUID(), occurredAt: Date(), appVersion: "0.0.1", build: "1",
                         platform: "iOS", system: "snes", stage: "selection", online: false, downloaded: true)
        }
        let pending = report()
        try store.save(report(), consent: nil)
        try store.save(report(), consent: UUID())
        try store.save(pending, consent: consent)
        do {
            try await store.uploadPending(consent: consent) { _ in throw URLError(.notConnectedToInternet) }
            XCTFail("Expected failed delivery")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
        let sent = expectation(description: "Sent once")
        sent.assertForOverFulfill = true
        try await FreezeLogStore(directory: directory).uploadPending(consent: consent) { report in
            XCTAssertEqual(report.id, pending.id)
            sent.fulfill()
        }
        await fulfillment(of: [sent], timeout: 1)
        try await store.uploadPending(consent: consent) { _ in XCTFail("Already sent") }
        XCTAssertEqual(DiagnosticsLog.files(in: directory).count, 3)
        DiagnosticsLog.deleteAll(in: directory)
        XCTAssertTrue(DiagnosticsLog.files(in: directory).isEmpty)
    }
}
