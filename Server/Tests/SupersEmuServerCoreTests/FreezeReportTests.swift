import Foundation
import GRDB
import Hummingbird
import HummingbirdTesting
import SupersEmuKit
@testable import SupersEmuServerCore
import XCTest

private let path = "/v1/diagnostics/freezes"

private func report(id: UUID = UUID(), stage: String = "artwork") -> FreezeReport {
    FreezeReport(id: id, occurredAt: Date(timeIntervalSince1970: 1_790_000_000),
                 appVersion: "1.2.3", build: "42", platform: "iOS", system: "snes",
                 stage: stage, online: true, downloaded: false)
}

extension CoreTests {
    func testLegacyClientsOnlyReceiveKnownScopeNames() async throws {
        let credentials = try store.createAPIToken(ownerUserID: admin.id, name: "local-cli", scopes: Scope.allCases)
        let reader = try store.createAPIToken(ownerUserID: admin.id, name: "reader", scopes: [.freezesRead])
        try await app().test(.live) { server in
            let url = try XCTUnwrap(URL(string: "http://localhost:\(try XCTUnwrap(server.port))"))
            let client = APIClient(baseURL: url, token: credentials.token)
            let legacy: MeResponse = try await client.get("/v1/me")
            let current = try await client.me()
            XCTAssertEqual(Set(legacy.scopes ?? []), [.libraryRead, .libraryWrite, .usersAdmin, .savesRead])
            XCTAssertEqual(Set(current.scopes ?? []), Set(Scope.allCases))
            let oldList: [TokenInfo] = try await client.get("/v1/admin/tokens")
            let list = try await client.tokens()
            XCTAssertFalse(oldList.contains { $0.scopes.contains(.freezesRead) })
            XCTAssertEqual(list.first { $0.id == reader.tokenID }?.scopes, [.freezesRead])
            let revoked: TokenInfo = try await client.send("DELETE", "/v1/admin/tokens/\(reader.tokenID)", body: Optional<String>.none)
            XCTAssertEqual(revoked.scopes, [])
        }
    }

    func testFreezeReportPermissionsAndPublicListener() async throws {
        let reader = try store.createAPIToken(ownerUserID: admin.id, name: "reader", scopes: [.freezesRead]).token
        let other = try store.createAPIToken(ownerUserID: admin.id, name: "other", scopes: [.savesRead, .libraryRead]).token
        let deviceHeaders: HTTPFields = [.authorization: "Bearer \(adminToken!)"]
        let readerHeaders: HTTPFields = [.authorization: "Bearer \(reader)"]
        let body = ByteBuffer(data: try SupersEmuJSON.encoder().encode(report()))
        try await Application(router: buildRouter(store: store, exposure: .publicInternet)).test(.router) { client in
            try await client.execute(uri: path, method: .post, headers: deviceHeaders, body: body) {
                XCTAssertEqual($0.status, .noContent)
            }
            try await client.execute(uri: path, method: .post, headers: readerHeaders, body: body) {
                XCTAssertEqual($0.status, .unauthorized)
            }
            for headers in [deviceHeaders, readerHeaders] {
                try await client.execute(uri: path, method: .get, headers: headers) { XCTAssertEqual($0.status, .notFound) }
            }
        }
        try await app().test(.router) { client in
            try await client.execute(uri: path, method: .post, body: body) { XCTAssertEqual($0.status, .unauthorized) }
            try await client.execute(uri: path, method: .post, headers: readerHeaders, body: body) {
                XCTAssertEqual($0.status, .forbidden)
            }
            for headers in [deviceHeaders, [.authorization: "Bearer \(other)"]] {
                try await client.execute(uri: path, method: .get, headers: headers) { XCTAssertEqual($0.status, .forbidden) }
            }
            for uri in ["/v1/library", "/v1/games/game", "/v1/saves/game", "/v1/admin/users", "/v1/cheats"] {
                try await client.execute(uri: uri, method: .get, headers: readerHeaders) { XCTAssertEqual($0.status, .forbidden, uri) }
            }
            try await client.execute(uri: path, method: .get, headers: readerHeaders) {
                XCTAssertEqual($0.headers[.cacheControl], "no-store")
                XCTAssertEqual(try self.decode([FreezeReport].self, $0).count, 1)
            }
        }
    }

    func testInvalidFreezeReportRejectedBeforeStorage() async throws {
        let headers: HTTPFields = [.authorization: "Bearer \(adminToken!)"]
        let data = try SupersEmuJSON.encoder().encode(report())
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let invalid = [("stage", "Load Game Title"), ("system", "personal path"), ("platform", "phone"),
                       ("appVersion", "1..2"), ("build", "42beta"), ("build", String(repeating: "9", count: 33)),
                       ("file", "title.rom"), ("id", "bad"), ("occurredAt", "soon")]
        try await app().test(.router) { client in
            for (key, value) in invalid {
                var changed = fields
                changed[key] = value
                let body = ByteBuffer(data: try JSONSerialization.data(withJSONObject: changed))
                try await client.execute(uri: path, method: .post, headers: headers, body: body) {
                    XCTAssertEqual($0.status, .badRequest, key)
                }
            }
            let oversized = ByteBuffer(data: data + Data(repeating: 32, count: 1024))
            try await client.execute(uri: path, method: .post, headers: headers, body: oversized) {
                XCTAssertEqual($0.status, .contentTooLarge)
            }
        }
        let count = try await store.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM freeze_reports") }
        XCTAssertEqual(count, 0)
    }

    func testPlayerReaderCannotGrantOtherScopesOrTargetAdmins() async throws {
        let player = try store.createUser(displayName: "Alex", role: .player)
        let full = try store.createAPIToken(ownerUserID: admin.id, name: "full", scopes: Scope.allCases).token
        let narrow = try store.createAPIToken(ownerUserID: admin.id, name: "narrow", scopes: [.usersAdmin]).token
        let read = CreateTokenRequest(name: "reader", scopes: [.freezesRead], playerID: player.id)
        let mixed = CreateTokenRequest(name: "mixed", scopes: [.freezesRead, .savesRead], playerID: player.id)
        let other = CreateTokenRequest(name: "other", scopes: [.freezesRead], playerID: admin.id)
        try await app().test(.router) { client in
            for (token, body, expected) in [(narrow, read, HTTPResponse.Status.forbidden), (full, mixed, .forbidden), (full, other, .notFound)] {
                let headers: HTTPFields = [.authorization: "Bearer \(token)", .contentType: "application/json"]
                try await client.execute(uri: "/v1/admin/tokens", method: .post, headers: headers,
                                         body: ByteBuffer(data: try SupersEmuJSON.encoder().encode(body))) {
                    XCTAssertEqual($0.status, expected)
                }
            }
        }
    }

    func testFreezeRetentionAndRetryArePerOwner() async throws {
        let player = try store.createUser(displayName: "Alex", role: .player)
        let playerDevice = try store.createDeviceToken(userID: player.id, deviceName: "Tablet").token
        let playerReader = try store.createAPIToken(ownerUserID: player.id, name: "reader", scopes: [.freezesRead]).token
        let adminReader = try store.createAPIToken(ownerUserID: admin.id, name: "reader", scopes: [.freezesRead]).token
        try await app().test(.live) { server in
            let baseURL = try XCTUnwrap(URL(string: "http://localhost:\(try XCTUnwrap(server.port))"))
            let device = APIClient(baseURL: baseURL, token: self.adminToken)
            let reports = (0...FreezeReports.limitPerUser).map { _ in report() }
            let sharedID = try XCTUnwrap(reports.last?.id)
            let playerReport = report(id: sharedID, stage: "launch")
            try await APIClient(baseURL: baseURL, token: playerDevice).uploadFreezeReport(playerReport)
            for entry in reports { try await device.uploadFreezeReport(entry) }
            try await device.uploadFreezeReport(report(id: sharedID, stage: "selection"))
            let adminList = try await APIClient(baseURL: baseURL, token: adminReader).freezeReports()
            let playerList = try await APIClient(baseURL: baseURL, token: playerReader).freezeReports()
            XCTAssertEqual(adminList, Array(reports.dropFirst().reversed()))
            XCTAssertEqual(playerList, [playerReport])
        }
    }
}
