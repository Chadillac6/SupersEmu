import Foundation
import Hummingbird
import HummingbirdCore
import HummingbirdTLS
import Logging
import NIOCore
import ServiceLifecycle
import SupersEmuKit

/// Options for `supersemu-server run`.
public struct ServerRunOptions: Sendable {
    public var hostname = "0.0.0.0"
    public var port = ServerDefaults.port
    /// Plain HTTP, for tests and local debugging only. Pairing payloads then carry no certificate pin.
    public var insecureHTTP = false
    /// Overrides the URLs put into pairing QR codes (otherwise LAN addresses are detected).
    public var advertiseURLs: [URL] = []
    public var bonjour = true
    /// Background libretro-database matching and thumbnail downloads after imports.
    public var metadata = true
    /// The launch daemon uses KeepAlive and should exit when Sparkle replaces its executable.
    public var exitWhenExecutableReplaced = false
    public var publicURL: URL?
    public var publicPort: Int?
    public var publicAccess: PublicAccessConfiguration?

    public init() {}
}

public enum ServerLauncher {
    /// Builds the HTTPS (or `--insecure-http`) application and the pairing environment it advertises.
    public static func makeApplication(store: ServerStore, options: ServerRunOptions,
                                       onServerRunning: @escaping @Sendable (any Channel) async -> Void = { _ in }) throws
        -> (application: Application<RouterResponder<SERequestContext>>,
            publicApplication: Application<RouterResponder<SERequestContext>>?,
            environment: PairingEnvironment) {
        let scheme = options.insecureHTTP ? "http" : "https"
        var server: HTTPServerBuilder = .http1()
        var pin: String?
        if !options.insecureHTTP {
            let identity = try TLSIdentity.loadOrCreate(paths: store.paths, commonName: store.serverName)
            server = try .tls(.http1(), tlsConfiguration: identity.serverConfiguration())
            pin = identity.sha256
        }
        let urls = options.advertiseURLs.isEmpty
            ? LocalNetwork.advertisedURLs(scheme: scheme, port: options.port)
            : options.advertiseURLs
        let detection = options.advertiseURLs.isEmpty
            ? URLDetection(scheme: scheme, port: options.port)
            : nil
        let publicAccess = options.publicAccess
        let environment = PairingEnvironment(
            urls: urls, certificateSHA256: pin, publicURL: publicAccess?.publicURL, detection: detection)
        let metadata = options.metadata ? MetadataService.standard(store: store) : nil
        let pairing = PairingServices(store: store)
        metadata?.enqueue()
        metadata?.startPeriodicRetry()
        let application = Application(
            router: buildRouter(store: store, metadata: metadata, certificateSHA256: pin,
                                 publicURL: publicAccess?.publicURL, pairing: pairing,
                                 remoteAccess: .listener(publicAccess)), server: server,
            configuration: .init(address: .hostname(options.hostname, port: options.port), serverName: "SupersEmu"),
            onServerRunning: onServerRunning)
        let publicApplication = publicAccess.map { access in
            Application(
                router: buildRouter(store: store, metadata: metadata, exposure: .publicInternet,
                                    certificateSHA256: pin, publicURL: access.publicURL, pairing: pairing),
                server: .http1(),
                configuration: .init(address: .hostname(Self.publicListenHost, port: access.listenPort), serverName: "SupersEmu"))
        }
        return (application, publicApplication, environment)
    }

    public static let publicListenHost = "127.0.0.1"

    /// How long a restore waits before closing connections, so the 202 for the restore request reaches the client.
    public static let restoreResponseGrace: Duration = .milliseconds(500)

    static func resolvePublicAccess(root: URL, options: ServerRunOptions, logger: Logger) -> ServerRunOptions {
        var resolved = options
        do {
            resolved.publicAccess = try PublicAccessConfiguration.load(
                root: root, publicURL: options.publicURL, listenPort: options.publicPort)
        } catch {
            resolved.publicAccess = nil
            resolved.publicURL = nil
            resolved.publicPort = nil
            logger.warning("Ignoring invalid public-access.json or public access override; public listener disabled")
        }
        return resolved
    }

    /// Runs until SIGTERM/SIGINT. The launch daemon calls this. Also runs the daily backup, and for a restore stops
    /// serving, closes the database, restores and starts serving again from the restored data.
    public static func run(store initial: ServerStore, options: ServerRunOptions) async throws {
        var store = initial
        var logger = Logger(label: "supersemu-server")
        logger.logLevel = .info
        var options = options
        options = resolvePublicAccess(root: store.paths.root, options: options, logger: logger)
        while true {
            let (application, publicApplication, environment) = try makeApplication(store: store, options: options)
            PairingEnvironment.current = environment
            logger.info("Serving \(options.insecureHTTP ? "HTTP (insecure)" : "HTTPS") on \(options.hostname):\(options.port)")
            logger.info("Pairing URLs: \(environment.urls.map(\.absoluteString).joined(separator: ", "))")
            if let pin = environment.certificateSHA256 { logger.info("Certificate SHA-256: \(pin)") }
            var advertiser: BonjourAdvertiser?
            if options.bonjour {
                do {
                    advertiser = try BonjourAdvertiser(
                        name: store.serverName, port: options.port,
                        txt: SupersEmuBonjour.txtRecord(scheme: options.insecureHTTP ? "http" : "https",
                                                        certificateSHA256: environment.certificateSHA256, serverName: store.serverName))
                } catch {
                    logger.warning("\(error)")
                }
            }
            var services: [any Service] = [application]
            if let publicApplication { services.append(publicApplication) }
            let group = ServiceGroup(services: services, gracefulShutdownSignals: [.sigterm, .sigint], logger: logger)
            let pending = PendingRestore()
            await store.backups.setRestoreHandler { info in
                pending.set(info)
                try? await Task.sleep(for: restoreResponseGrace)
                await group.triggerGracefulShutdown()
            }
            let scheduler = Task { [backups = store.backups] in await BackupScheduler.run(backups, logger: logger) }
            defer { scheduler.cancel() }
            let executableWatcher: Task<Void, Never>?
            if options.exitWhenExecutableReplaced,
               let executableURL = Bundle.main.executableURL,
               let originalIdentity = Self.executableIdentity(at: executableURL) {
                executableWatcher = Task {
                    while !Task.isCancelled {
                        do {
                            try await Task.sleep(for: .seconds(60))
                        } catch {
                            return
                        }
                        guard !Task.isCancelled else { return }
                        if Self.executableWasReplaced(original: originalIdentity,
                                                      current: Self.executableIdentity(at: executableURL)) {
                            logger.info("Server binary was replaced by an update; exiting so launchd starts the new version")
                            await group.triggerGracefulShutdown()
                            return
                        }
                    }
                }
            } else {
                executableWatcher = nil
            }
            do {
                try await group.run()
            } catch {
                executableWatcher?.cancel()
                advertiser?.stop()
                throw error
            }
            executableWatcher?.cancel()
            await executableWatcher?.value
            scheduler.cancel()
            await scheduler.value
            advertiser?.stop()
            await store.backups.setRestoreHandler(nil)

            guard let info = pending.value else { return }
            let paths = store.paths
            logger.notice("Stopped serving to restore backup \(info.id) from \(info.path)")
            do {
                try store.close()
            } catch {
                logger.error("Couldn't close the database for the restore, kept the current data: \(error)")
                await store.backups.finishRestore()
                continue
            }
            var record: BackupManager.RestoreRecord?
            do {
                let restored = try BackupManager.applyRestore(folder: URL(fileURLWithPath: info.path, isDirectory: true), to: paths)
                record = restored
                logger.notice("Restored backup \(info.id); the replaced data is in \(restored.safety.path)")
            } catch {
                logger.error("Restore failed, kept the current data: \(error)")
            }
            do {
                store = try ServerStore.open(paths: paths)
            } catch {
                // Never serve a closed store: put the previous data back, or exit so launchd restarts the daemon.
                guard let record else { throw error }
                logger.error("The restored data didn't open (\(error)); putting the previous data back")
                record.revert(paths)
                store = try ServerStore.open(paths: paths)
            }
        }
    }

    static func executableIdentity(at url: URL) -> ExecutableIdentity? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileNumber = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
              let modificationDate = attributes[.modificationDate] as? Date,
              let size = (attributes[.size] as? NSNumber)?.uint64Value else { return nil }
        return ExecutableIdentity(systemFileNumber: fileNumber, modificationDate: modificationDate, size: size)
    }

    static func executableWasReplaced(original: ExecutableIdentity, current: ExecutableIdentity?) -> Bool {
        guard let current else { return false }
        return current != original
    }
}

struct ExecutableIdentity: Equatable, Sendable {
    var systemFileNumber: UInt64
    var modificationDate: Date
    var size: UInt64
}

private final class PendingRestore: @unchecked Sendable {
    private let lock = NSLock()
    private var info: BackupInfo?
    func set(_ info: BackupInfo) { lock.withLock { self.info = info } }
    var value: BackupInfo? { lock.withLock { info } }
}

/// First-run setup shared by `bootstrap` and `run --bootstrap`.
public enum ServerBootstrap {
    /// Creates the admin user if there is none and, when missing, a local admin token file that Server mode
    /// and the CLI read. As root (the launch daemon) the file is `root:admin 0640` so local admins can read it.
    @discardableResult
    public static func ensureAdmin(store: ServerStore, displayName: String, rotateToken: Bool = false) throws -> (admin: UserInfo, wroteToken: Bool) {
        let admin = try store.adminUser() ?? store.createUser(displayName: displayName, role: .admin)
        let url = store.paths.adminToken
        if !rotateToken, FileManager.default.fileExists(atPath: url.path) {
            // Let an upgraded Mac mini issue a freezes:read token. Match the original full
            // bootstrap credential by hash, since any bot can also be named "local-cli".
            if let token = try? String(contentsOf: url, encoding: .utf8) {
                try store.db.write { db in
                    try db.execute(sql: """
                        UPDATE api_tokens SET scopes = scopes || ?
                        WHERE owner_user_id = ? AND token_hash = ? AND name = 'local-cli' AND revoked_at IS NULL
                          AND scopes = 'library:read,library:write,users:admin,saves:read'
                        """, arguments: ["," + Scope.freezesRead.rawValue, admin.id, ServerStore.hash(token)])
                }
            }
            return (admin, false)
        }
        let (tokenID, token) = try store.createAPIToken(ownerUserID: admin.id, name: "local-cli", scopes: Scope.allCases)
        let runningAsRoot = getuid() == 0
        // Prepared beside the real file and renamed over it, so a failed rotation keeps the old token file.
        let staged = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        do {
            guard FileManager.default.createFile(atPath: staged.path, contents: Data(token.utf8),
                                                 attributes: [.posixPermissions: runningAsRoot ? 0o640 : 0o600]) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
            }
            if runningAsRoot, chown(staged.path, 0, 80) != 0 { // gid 80 = admin
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPERM)
            }
            guard rename(staged.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch {
            try? FileManager.default.removeItem(at: staged)
            // Never leave a live all-scope token behind that no file holds.
            try? store.revokeAPIToken(tokenID)
            throw error
        }
        return (admin, true)
    }
}
