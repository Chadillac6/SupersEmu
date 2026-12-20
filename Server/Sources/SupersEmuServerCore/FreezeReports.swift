import Foundation
import GRDB
import Hummingbird
import SupersEmuKit

extension FreezeReport: ResponseEncodable {}

enum FreezeReports {
    static let limitPerUser = 50

    static func registerMigration(_ migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v14_freeze_reports") { db in
            try db.execute(sql: """
                CREATE TABLE freeze_reports (
                    sequence INTEGER PRIMARY KEY,
                    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    report_id TEXT NOT NULL,
                    payload BLOB NOT NULL,
                    UNIQUE(user_id, report_id)
                )
                """)
        }
    }

    static func registerRoutes(_ group: RouterGroup<SERequestContext>, store: ServerStore, exposure: RouterExposure) {
        group.post("diagnostics/freezes") { request, context in
            let auth = try context.caller()
            guard auth.deviceID != nil else {
                throw HTTPError(.forbidden, message: "Only paired devices can upload freeze reports")
            }
            var request = request
            let body = try await request.collectBody(upTo: 1024)
            let data = Data(body.readableBytesView)
            guard let report = try? SupersEmuJSON.decoder().decode(FreezeReport.self, from: data),
                  report.isValid,
                  let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  fields.count == 9 else {
                throw HTTPError(.badRequest, message: "Invalid freeze report")
            }
            try save(report, for: auth.user.id, store: store)
            return Response(status: .noContent)
        }

        guard exposure == .local else { return }
        group.get("diagnostics/freezes") { _, context in
            let auth = try context.caller()
            try auth.require(.freezesRead)
            let payloads = try store.db.read { db in
                try Data.fetchAll(db, sql: """
                    SELECT payload FROM freeze_reports WHERE user_id = ? ORDER BY sequence DESC LIMIT ?
                    """, arguments: [auth.user.id, limitPerUser])
            }
            let decoder = SupersEmuJSON.decoder()
            let reports = try payloads.map { try decoder.decode(FreezeReport.self, from: $0) }
            return EditedResponse(headers: [.cacheControl: "no-store"], response: reports)
        }
    }

    private static func save(_ report: FreezeReport, for userID: String, store: ServerStore) throws {
        // Store only the typed fields. A retry preserves the original payload and receipt order.
        let payload = try SupersEmuJSON.encoder().encode(report)
        try store.db.write { db in
            try db.execute(sql: """
                INSERT INTO freeze_reports (user_id, report_id, payload) VALUES (?, ?, ?)
                ON CONFLICT(user_id, report_id) DO NOTHING
                """, arguments: [userID, report.id.uuidString, payload])
            guard db.changesCount > 0 else { return }
            try db.execute(sql: """
                DELETE FROM freeze_reports WHERE sequence IN (
                    SELECT sequence FROM freeze_reports WHERE user_id = ? ORDER BY sequence DESC LIMIT -1 OFFSET ?
                )
                """, arguments: [userID, limitPerUser])
        }
    }
}
