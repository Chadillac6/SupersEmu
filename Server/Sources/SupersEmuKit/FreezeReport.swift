import Foundation

/// A selection interrupted before the app could return to its main run loop.
public struct FreezeReport: Codable, Sendable, Equatable {
    public let id: UUID
    public let occurredAt: Date
    public let appVersion: String
    public let build: String
    public let platform: String
    public let system: String
    public let stage: String
    public let online: Bool
    public let downloaded: Bool

    public init(id: UUID, occurredAt: Date, appVersion: String, build: String, platform: String,
                system: String, stage: String, online: Bool, downloaded: Bool) {
        self.id = id
        self.occurredAt = occurredAt
        self.appVersion = appVersion
        self.build = build
        self.platform = platform
        self.system = system
        self.stage = stage
        self.online = online
        self.downloaded = downloaded
    }

    package var isValid: Bool {
        func dottedNumber(_ value: String) -> Bool {
            value.utf8.count <= 32 &&
                value.range(of: #"\A[0-9]+(?:\.[0-9]+)*\z"#, options: .regularExpression) != nil
        }
        return dottedNumber(appVersion) && dottedNumber(build) &&
            ["iOS", "macOS"].contains(platform) &&
            (system == "unknown" || SystemID(rawValue: system) != nil) &&
            ["selection", "details", "artwork", "download", "launch"].contains(stage)
    }
}

extension APIClient {
    public func uploadFreezeReport(_ report: FreezeReport) async throws {
        guard report.isValid else {
            throw EncodingError.invalidValue(report, .init(codingPath: [], debugDescription: "Invalid freeze report"))
        }
        let body = try SupersEmuJSON.encoder().encode(report)
        _ = try await raw("POST", "/v1/diagnostics/freezes", body: body)
    }

    public func freezeReports() async throws -> [FreezeReport] {
        try await get("/v1/diagnostics/freezes")
    }
}
