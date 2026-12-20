import ArgumentParser
import SupersEmuKit

struct Diagnostics: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Read diagnostics from the local server.", subcommands: [Freezes.self])

    struct Freezes: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "List the token owner's recent freeze reports (freezes:read), newest received first.")
        @OptionGroup var connection: Connection

        func run() async throws {
            try await CLIOutput.run(json: connection.json) {
                let reports = try await connection.client().freezeReports()
                if connection.json { return try CLIOutput.json(reports) }
                CLIOutput.table(["OCCURRED", "VERSION", "BUILD", "PLATFORM", "SYSTEM", "STAGE", "ONLINE", "DOWNLOADED"], reports.map {
                    [CLIOutput.date($0.occurredAt), $0.appVersion, $0.build, $0.platform, $0.system, $0.stage,
                     String($0.online), String($0.downloaded)]
                })
            }
        }
    }
}
