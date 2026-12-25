import Foundation
import SwiftUI
import CryptoKit

/// Downloads and applies patch packages from the online catalog.
///
/// The IPA ships with NO embedded patches. Every `.3105` package is fetched
/// from PatchHub (`/api/mobile/catalog`) and kept in the protected session directory.
/// Toggling a card on/off applies or restores the corresponding project.
@MainActor
final class PatchCatalogStore: ObservableObject {
    static let shared = PatchCatalogStore()
    @Published var items: [FilzaLicense.CatalogItem] = []
    @Published var downloadError: String? = nil
    @Published var activeID: String?
    @Published private(set) var isRefreshing = false
    @Published private(set) var enabledGames: Set<String> = Set(SelectedGame.allCases.map(\.rawValue))
    @Published private(set) var enabledFeatures: Set<PatchCatalog.Category> = Set(PatchCatalog.Category.allCases)
    @Published private(set) var maintenanceEnabled = false
    @Published private(set) var maintenanceMessage = "O app está temporariamente em manutenção. Tente novamente mais tarde."
    @Published private(set) var enabledIDs: Set<String> = []
    private var enabledStateSyncRevision: UInt64 = 0

    private let cacheDir: URL
    private var refreshInFlight = false
    private var readyFilenames: Set<String> = []
    private var inFlightDownloads: [String: Task<PatchHubDownloadOutcome, Never>] = [:]
    private var eventStreamTask: Task<Void, Never>?
    private let remoteIndexKey = "PatchHub.remotePackageFilenames.v1"
    private let catalogCacheKey = "PatchHub.catalog.cache.v1"
    private var clientKey: String?
    private var clientDeviceID: String?
    private var secureSession: PatchHubSecureSession?

    init() {
        cacheDir = (try? PatchProjectLibrary.packageRootURL())
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(".fp-session", isDirectory: true)
                .appendingPathComponent(".packages", isDirectory: true)
        // Do not hydrate patches or passwords from the legacy unauthenticated cache.
        UserDefaults.standard.removeObject(forKey: catalogCacheKey)
        prefetchIcons(for: items)
    }

    deinit {
        eventStreamTask?.cancel()
    }

    // MARK: - Load catalog + prefetch all files in small batches

    func activateSession(clientKey: String, deviceID: String) {
        guard !clientKey.isEmpty, !deviceID.isEmpty else {
            clearForInvalidLicense()
            return
        }
        if self.clientKey != clientKey || self.clientDeviceID != deviceID {
            secureSession = nil
            readyFilenames.removeAll()
        }
        self.clientKey = clientKey
        self.clientDeviceID = deviceID
        if eventStreamTask == nil {
            eventStreamTask = Task { [weak self] in await self?.listenForCatalogChanges() }
        }
        Task { await refresh() }
    }

    func suspendSession() {
        enabledStateSyncRevision &+= 1
        eventStreamTask?.cancel()
        eventStreamTask = nil
        clientKey = nil
        clientDeviceID = nil
        secureSession = nil
        readyFilenames.removeAll()
        items.removeAll()
        enabledGames = Set(SelectedGame.allCases.map(\.rawValue))
        enabledFeatures = Set(PatchCatalog.Category.allCases)
        maintenanceEnabled = false
        maintenanceMessage = Self.defaultMaintenanceMessage
        UserDefaults.standard.removeObject(forKey: catalogCacheKey)
    }

    /// Publishes catalog metadata immediately, then prefetches missing packages
    /// two at a time. The UI must remain usable for the whole prefetch.
    func refresh() async {
        guard let clientKey, let clientDeviceID else {
            items.removeAll()
            return
        }
        guard !refreshInFlight else { return }
        refreshInFlight = true
        isRefreshing = true
        downloadError = nil

        let response = await FilzaLicense.fetchCatalog(clientKey: clientKey, deviceID: clientDeviceID)
        // Keep the network gate only around the catalog request. Package
        // prefetch is background work and must never delay the next SSE update.
        refreshInFlight = false
        isRefreshing = false
        guard let catalog = response.catalog else {
            if response.failureMessage == "CLIENT_KEY_REJECTED" {
                clearForInvalidLicense()
                downloadError = "A licença não está válida. Os patches remotos foram removidos."
                return
            }
            downloadError = response.failureMessage
                ?? (items.isEmpty
                    ? "Não foi possível carregar as opções. Verifique sua conexão e tente novamente."
                    : "Não foi possível atualizar; mantendo as opções já carregadas.")
            return
        }

        let filteredItems = catalog.items.filter { item in
            let game = (item.game ?? SelectedGame.ffNormal.rawValue).lowercased()
            let feature = PatchCatalog.Category(remoteFeature: item.cat)
            return enabledGamesFor(catalog).contains(game) && feature.map(enabledFeaturesFor(catalog).contains) == true
        }
        let incoming = Self.orderedCatalogItems(filteredItems)
        removePackagesNoLongerPublished(keeping: Set(incoming.map { filename(for: $0) }))
        publishCatalogIfChanged(incoming, catalog: catalog)
        prefetchIcons(for: incoming)
        guard !incoming.isEmpty else {
            PatchProjectStore.shared.reload()
            syncEnabledStates()
            downloadError = "Nenhum patch .3105 está publicado no PatchHub no momento. Publique/ative um pacote no site e atualize."
            return
        }

        // Skip packages already verified in this process, but re-check their
        // path in case the cache was removed while the app was open.
        let knownReady = readyFilenames
        let candidates = incoming.filter { item in
            let filename = self.filename(for: item)
            guard knownReady.contains(filename) else { return true }
            return !FileManager.default.fileExists(atPath: cacheDir.appendingPathComponent(filename).path)
        }

        guard !candidates.isEmpty else {
            PatchProjectStore.shared.reload()
            syncEnabledStates()
            return
        }

        var failedDownloads = 0
        var firstDownloadFailure: String?
        let batchSize = 2
        for start in stride(from: 0, to: candidates.count, by: batchSize) {
            let end = min(start + batchSize, candidates.count)
            let batch = Array(candidates[start..<end])
            await withTaskGroup(of: (String, PatchHubDownloadOutcome).self) { group in
                for item in batch {
                    let expectedFilename = filename(for: item)
                    let store = self
                    group.addTask {
                        (expectedFilename, await store.ensureDownloaded(item))
                    }
                }
                for await (expectedFilename, outcome) in group {
                    switch outcome {
                    case .success:
                        readyFilenames.insert(expectedFilename)
                    case .failure(let reason):
                        failedDownloads += 1
                        if firstDownloadFailure == nil { firstDownloadFailure = reason }
                    }
                }
            }
        }

        PatchProjectStore.shared.reload()
        syncEnabledStates()
        if failedDownloads > 0 {
            let detail = firstDownloadFailure.map { " Primeiro erro: \($0)" } ?? ""
            downloadError = "Não foi possível carregar \(failedDownloads) opção(ões). Elas continuam visíveis; toque para tentar novamente.\(detail)"
        }
    }

    private func listenForCatalogChanges() async {
        let endpoint = FilzaLicense.patchHubBaseURL.appendingPathComponent("api/mobile/patches/events")
        while !Task.isCancelled {
            guard let clientKey, let clientDeviceID else { return }
            do {
                var request = URLRequest(url: endpoint)
                request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                request.setValue("Bearer \(clientKey)", forHTTPHeaderField: "Authorization")
                request.setValue(clientDeviceID, forHTTPHeaderField: "X-PatchHub-Device-Id")
                request.timeoutInterval = 0
                let session = FilzaLicense.hostBoundSession(allowedHost: FilzaLicense.patchHubBaseURL.host ?? "painel.proxysystem.org")
                defer { session.invalidateAndCancel() }
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode) else {
                    throw URLError(.badServerResponse)
                }
                var eventName: String?
                var eventData: [String] = []
                for try await line in bytes.lines {
                    if Task.isCancelled { return }
                    if line.hasPrefix("event:") {
                        eventName = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                    } else if line.hasPrefix("data:") {
                        eventData.append(line.dropFirst(5).trimmingCharacters(in: .whitespaces))
                    } else if line.isEmpty {
                        if !eventData.isEmpty,
                           let data = eventData.joined(separator: "\n").data(using: .utf8),
                           let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                            RemoteTheme.shared.apply(payload["themeColor"] as? String)
                        }
                        if eventName == "ready" || eventName == "patch" || eventName == "catalog" {
                            eventName = nil
                            eventData.removeAll(keepingCapacity: true)
                            await refresh()
                        } else {
                            eventName = nil
                            eventData.removeAll(keepingCapacity: true)
                        }
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                // Polling/foreground refresh remains the fallback when SSE is unavailable.
            }
            if !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func publishCatalogIfChanged(_ incoming: [FilzaLicense.CatalogItem], catalog: FilzaLicense.Catalog) {
        RemoteTheme.shared.apply(catalog.themeColor)
        let newGames = enabledGamesFor(catalog)
        let newFeatures = enabledFeaturesFor(catalog)
        let newMaintenanceMessage = Self.normalizedMaintenanceMessage(catalog.maintenanceMessage)
        let previousByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, newer in newer })
        for item in incoming {
            if let previous = previousByID[item.id],
               Self.catalogFingerprint(previous) != Self.catalogFingerprint(item) {
                readyFilenames.remove(filename(for: item))
            }
        }
        let oldSignature = items.map(Self.catalogFingerprint)
        let newSignature = incoming.map(Self.catalogFingerprint)
        if oldSignature != newSignature || enabledGames != newGames || enabledFeatures != newFeatures || maintenanceEnabled != catalog.maintenanceEnabled || maintenanceMessage != newMaintenanceMessage {
            enabledGames = newGames
            enabledFeatures = newFeatures
            items = incoming
            maintenanceEnabled = catalog.maintenanceEnabled
            maintenanceMessage = newMaintenanceMessage
        }
    }

    private static func catalogFingerprint(_ item: FilzaLicense.CatalogItem) -> String {
        var fields: [String] = []
        fields.reserveCapacity(14)
        fields.append(item.id)
        fields.append(item.name)
        fields.append(item.file)
        fields.append(item.url)
        fields.append(item.cat ?? "")
        fields.append(item.img ?? "")
        fields.append(item.game ?? "")
        fields.append(String(item.extra ?? false))
        fields.append(String(item.rank ?? -1))
        fields.append(String(item.packageSize ?? -1))
        fields.append(item.packageSha256 ?? "")
        fields.append(String(item.packageFormatVersion ?? -1))
        fields.append(String(item.isPasswordProtected ?? false))
        fields.append(String(item.secureTransportVersion ?? -1))
        return fields.joined(separator: "|")
    }

    static let defaultMaintenanceMessage = "O app está temporariamente em manutenção. Tente novamente mais tarde."

    private static func normalizedMaintenanceMessage(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultMaintenanceMessage : trimmed
    }

    private func enabledGamesFor(_ catalog: FilzaLicense.Catalog) -> Set<String> {
        let values = Set(catalog.enabledGames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        return values.isEmpty ? Set(SelectedGame.allCases.map(\.rawValue)) : values
    }

    private func enabledFeaturesFor(_ catalog: FilzaLicense.Catalog) -> Set<PatchCatalog.Category> {
        let values = Set(catalog.enabledFeatures.compactMap { PatchCatalog.Category(remoteFeature: $0) })
        return values.isEmpty ? Set(PatchCatalog.Category.allCases) : values
    }

    private nonisolated static func orderedCatalogItems(_ items: [FilzaLicense.CatalogItem]) -> [FilzaLicense.CatalogItem] {
        items.enumerated().sorted { lhs, rhs in
            if let leftRank = lhs.element.rank, let rightRank = rhs.element.rank, leftRank != rightRank {
                return leftRank < rightRank
            }
            if lhs.element.rank != nil && rhs.element.rank == nil { return true }
            if lhs.element.rank == nil && rhs.element.rank != nil { return false }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private func prefetchIcons(for catalogItems: [FilzaLicense.CatalogItem]) {
        let urls = catalogItems.compactMap { item -> URL? in
            guard let rawURL = item.img else { return nil }
            return URL(string: rawURL)
        }
        guard !urls.isEmpty else { return }
        Task(priority: .utility) {
            await PatchIconLoader.prefetch(urls: urls)
        }
    }

    private func removePackagesNoLongerPublished(keeping current: Set<String>) {
        let previous = Set(UserDefaults.standard.stringArray(forKey: remoteIndexKey) ?? [])
        let stale = previous.subtracting(current)
        if !stale.isEmpty {
            let libraries = PatchProjectLibrary.load()
            for filename in stale {
                if let library = libraries.first(where: { $0.packageURL.lastPathComponent == filename }),
                   let receipt = DevicePatchService.latestReceipt(projectID: library.id) {
                    try? DevicePatchService.restore(receipt: receipt)
                }
                try? FileManager.default.removeItem(at: cacheDir.appendingPathComponent(filename))
            }
            PatchProjectStore.shared.reload()
        }
        UserDefaults.standard.set(Array(current), forKey: remoteIndexKey)
    }

    private func filename(for item: FilzaLicense.CatalogItem) -> String {
        item.localFilename
    }

    /// Reuses a prefetch task when the user taps an item that is already being
    /// downloaded. Cache decryption and validation run away from the UI thread.
    private func ensureDownloaded(_ item: FilzaLicense.CatalogItem) async -> PatchHubDownloadOutcome {
        let filename = filename(for: item)
        let destination = cacheDir.appendingPathComponent(filename)

        if let existing = inFlightDownloads[item.id] {
            return await existing.value
        }

        let deviceIDForCache = clientDeviceID ?? ""
        let validCache = await Task.detached(priority: .utility) {
            Self.isValidCachedPackage(at: destination, catalogItem: item, deviceID: deviceIDForCache)
        }.value
        if validCache {
            readyFilenames.insert(filename)
            return .success(destination)
        }

        // Re-check after the asynchronous disk validation: another caller may
        // have started or completed the download while this task was suspended.
        if let existing = inFlightDownloads[item.id] {
            return await existing.value
        }

        guard let clientKey, let clientDeviceID else {
            return .failure("A sessão da licença foi encerrada. Entre novamente.")
        }
        guard await ensureSecureSession(), let activeSecureSession = secureSession else {
            return .failure(downloadError ?? "Não foi possível estabelecer uma sessão segura com o PatchHub.")
        }
        let task = Task.detached(priority: .userInitiated) {
            await FilzaLicense.downloadItem(
                item,
                clientKey: clientKey,
                deviceID: clientDeviceID,
                secureSession: activeSecureSession
            )
        }
        inFlightDownloads[item.id] = task
        let result = await task.value
        inFlightDownloads[item.id] = nil
        if case .success = result { readyFilenames.insert(filename) }
        return result
    }

    private nonisolated static func isValidCachedPackage(
        at url: URL,
        catalogItem: FilzaLicense.CatalogItem,
        deviceID: String
    ) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path),
              catalogItem.secureTransportVersion == 2,
              !deviceID.isEmpty else { return false }
        do {
            // Migrate legacy plaintext cache entries, then require the signed
            // device-bound receipt before trusting a local remote package.
            try PatchProjectLibrary.ensureProtectedAtRest(at: url)
            let data = try PatchProjectLibrary.readPackage(at: url)
            guard let receipt = try PatchKeyStore.loadVerifiedReceipt(for: catalogItem.id),
                  PatchHubSecureProtocol.verifyCachedPackage(
                    receiptData: receipt,
                    item: catalogItem,
                    deviceID: deviceID,
                    packageData: data
                  ) else {
                return false
            }
            guard let expectedSize = catalogItem.packageSize,
                  expectedSize > 0,
                  expectedSize <= 25 * 1024 * 1024,
                  data.count == expectedSize,
                  let expectedHash = catalogItem.packageSha256?.lowercased(),
                  expectedHash.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
                  let expectedFormat = catalogItem.packageFormatVersion,
                  Self.sha256(data) == expectedHash else {
                throw PatchPackageError.invalidPasswordOrCorruptedPackage
            }
            let summary = try PatchPackageCodec.inspect(data)
            guard summary.schemaVersion == expectedFormat else {
                throw PatchPackageError.unsupportedVersion
            }
            if summary.isPasswordProtected {
                guard let contentKey = try PatchKeyStore.load(for: summary) else {
                    throw PatchPackageError.invalidPasswordOrCorruptedPackage
                }
                _ = try PatchPackageCodec.decode(data, contentKey: contentKey)
            } else {
                _ = try PatchPackageCodec.decode(data, password: nil)
            }
            return true
        } catch {
            // Preserve prior/legacy cache bytes for recovery, but never mark an
            // unsigned or corrupt package ready for application.
            return false
        }
    }

    private func ensureSecureSession() async -> Bool {
        guard let clientKey, let clientDeviceID else { return false }
        if let secureSession,
           secureSession.deviceIDHash == PatchHubSecureProtocol.sha256(Data(clientDeviceID.utf8)),
           secureSession.expiresAt > Int64(Date().timeIntervalSince1970) + 60 {
            return true
        }
        do {
            secureSession = try await PatchHubSecureProtocol.establishSession(
                clientKey: clientKey,
                deviceID: clientDeviceID
            )
            return secureSession != nil
        } catch SecureProtocolError.licenseRejected {
            clearForInvalidLicense()
            return false
        } catch {
            secureSession = nil
            downloadError = "Não foi possível criar a sessão criptográfica deste dispositivo. Verifique a licença e se o PatchHub foi atualizado."
            return false
        }
    }

    func verifyLicenseBeforeApplyingRemotePatch() async -> Bool {
        guard let clientKey, !clientKey.isEmpty else {
            clearForInvalidLicense()
            return false
        }
        let result = await FilzaLicense.validate(key: clientKey)
        guard result.valid else {
            clearForInvalidLicense()
            downloadError = "A licença expirou ou foi revogada. Os patches remotos foram bloqueados."
            return false
        }
        return true
    }

    private nonisolated static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func normalizedCategory(_ raw: String?) -> String? {
        PatchCatalog.Category(remoteFeature: raw)?.rawValue
    }

    // MARK: - Enabled state (persisted per item id)

    func isEnabled(_ item: FilzaLicense.CatalogItem) -> Bool {
        enabledIDs.contains(item.id)
    }

    func setEnabledState(_ isEnabled: Bool, for itemID: String) {
        enabledStateSyncRevision &+= 1
        var updated = enabledIDs
        if isEnabled { updated.insert(itemID) }
        else { updated.remove(itemID) }
        enabledIDs = updated
    }

    func setEnabledState(_ isEnabled: Bool, localFilename: String) {
        guard let item = items.first(where: { $0.localFilename == localFilename }) else { return }
        setEnabledState(isEnabled, for: item.id)
    }

    /// Clears the in-memory catalog state immediately after a full reset.
    /// The journals are already restored on disk; without this explicit clear,
    /// the old card could remain visually marked as active until a later sync.
    func clearEnabledStates() {
        enabledStateSyncRevision &+= 1
        activeID = nil
        enabledIDs.removeAll()
    }

    /// Fail closed when the license is invalid or expired.
    func clearForInvalidLicense() {
        suspendSession()
        for task in inFlightDownloads.values { task.cancel() }
        inFlightDownloads.removeAll()
        items.removeAll()
        enabledGames = Set(SelectedGame.allCases.map(\.rawValue))
        enabledFeatures = Set(PatchCatalog.Category.allCases)
        maintenanceEnabled = false
        maintenanceMessage = Self.defaultMaintenanceMessage
        readyFilenames.removeAll()
        enabledIDs.removeAll()
        activeID = nil
        downloadError = "A licença não está válida. Os patches remotos foram removidos."
        PatchProjectLibrary.purgeRemoteSession()
        PatchProjectStore.shared.reload()
    }

    func syncEnabledStates() {
        enabledStateSyncRevision &+= 1
        let revision = enabledStateSyncRevision
        let catalog = items
        Task { [weak self] in
            let ids = await Task.detached(priority: .utility) {
                let libraries = PatchProjectLibrary.load()
                let pending = Set(DevicePatchService.pendingReceipts().map(\.projectID))
                return Set(catalog.compactMap { item -> String? in
                    guard let library = libraries.first(where: { $0.packageURL.lastPathComponent == item.localFilename }),
                          pending.contains(library.uniqueID) || pending.contains(library.id) else { return nil }
                    return item.id
                })
            }.value
            guard let self, self.enabledStateSyncRevision == revision else { return }
            self.enabledIDs = ids
        }
    }

    // MARK: - Download only (automatic selection)

    func downloadOnly(_ item: FilzaLicense.CatalogItem, onMain: @escaping (String, UUID?) -> Void) {
        guard activeID == nil else {
            onMain("Aguarde o patch atual terminar.", nil)
            return
        }
        activeID = item.id

        Task { [weak self] in
            guard let self else { return }
            var message = "PATCH BAIXADO — PRONTO PARA SELECIONAR"
            var selectedID: UUID?

            guard await self.verifyLicenseBeforeApplyingRemotePatch() else {
                self.activeID = nil
                onMain("A licença expirou ou foi revogada. Entre novamente para baixar patches remotos.", nil)
                return
            }
            switch await self.ensureDownloaded(item) {
            case .failure(let reason):
                message = "ERRO NO DOWNLOAD — \(reason)"
            case .success:
                let packageState = await Task.detached(priority: .userInitiated) { () -> (UUID?, Bool) in
                    guard let libraryItem = PatchProjectLibrary.load()
                        .first(where: { $0.packageURL.lastPathComponent == item.localFilename }) else {
                        return (nil, false)
                    }
                    return (libraryItem.project == nil ? nil : libraryItem.uniqueID, libraryItem.project == nil)
                }.value
                selectedID = packageState.0
                if packageState.1 {
                    message = "PACOTE BAIXADO, MAS BLOQUEADO — TOQUE NO PATCH PARA DESBLOQUEAR."
                } else if selectedID == nil {
                    message = "ERRO — PATCH BAIXADO, MAS AINDA NÃO ESTÁ PRONTO."
                }
            }

            self.activeID = nil
            onMain(message, selectedID)
        }
    }

    // MARK: - Toggle apply / restore

    func toggle(_ item: FilzaLicense.CatalogItem, onMain: @escaping (String) -> Void) {
        guard activeID == nil else {
            onMain("Aguarde o patch atual terminar.")
            return
        }
        let wasOn = isEnabled(item)
        activeID = item.id
        let filename = item.localFilename
        let itemID = item.id
        setEnabledState(!wasOn, for: itemID)
        let categoryKey = Self.normalizedCategory(item.cat)
        let selectedGameKey = item.game ?? SelectedGame.ffNormal.rawValue
        let sameCategoryPeers = categoryKey.map { selectedCategory in
            items.filter { candidate in
                candidate.id != item.id
                    && (candidate.game ?? SelectedGame.ffNormal.rawValue) == selectedGameKey
                    && Self.normalizedCategory(candidate.cat) == selectedCategory
            }
        } ?? []

        Task { [weak self] in
            guard let self else { return }
            var message: String
            var resultOn = wasOn
            var restoredPeerIDs = Set<String>()
            var packageReady = wasOn
            var downloadFailure: String?
            if !wasOn {
                guard await self.verifyLicenseBeforeApplyingRemotePatch() else {
                    self.activeID = nil
                    onMain("A licença expirou ou foi revogada. Entre novamente para aplicar patches remotos.")
                    return
                }
                switch await self.ensureDownloaded(item) {
                case .success:
                    packageReady = true
                case .failure(let reason):
                    packageReady = false
                    downloadFailure = reason
                }
            }

            if !packageReady {
                message = "ERRO NO DOWNLOAD — \(downloadFailure ?? "Não foi possível validar o pacote .3105.")"
            } else {
                if !wasOn {
                    let isLocked = await Task.detached(priority: .utility) {
                        PatchProjectLibrary.load()
                            .first(where: { $0.packageURL.lastPathComponent == filename })?.isLocked ?? false
                    }.value
                    if isLocked {
                        self.setEnabledState(wasOn, for: itemID)
                        self.activeID = nil
                        onMain("PACOTE BAIXADO, MAS BLOQUEADO — TOQUE NO PATCH PARA DESBLOQUEAR.")
                        return
                    }
                }
                let result = await Task.detached(priority: .userInitiated) { () -> (String, Bool, Set<String>) in
                    var restored = Set<String>()
                    do {
                        if wasOn {
                            if let lib = PatchProjectLibrary.load().first(where: { $0.packageURL.lastPathComponent == filename }) {
                                let receiptIDs: Set<UUID> = [lib.uniqueID, lib.id]
                                let restoration = DevicePatchService.restoreAllReceipts(
                                    projectIDs: receiptIDs,
                                    allowModifiedPatchedFiles: true
                                )
                                guard restoration.ok else {
                                    return ("ERRO — \(restoration.error ?? "Não foi possível confirmar a desativação do patch.")", true, restored)
                                }
                                return ("CONCLUÍDO", false, restored)
                            }
                            return ("DESATIVADO — NENHUM PATCH ATIVO", false, restored)
                        }

                        let libraries = PatchProjectLibrary.load()
                        let peerProjectIDs = Set(sameCategoryPeers.flatMap { peer -> [UUID] in
                            guard let library = libraries.first(where: { $0.packageURL.lastPathComponent == peer.localFilename }) else {
                                return []
                            }
                            return [library.uniqueID, library.id]
                        })
                        if !peerProjectIDs.isEmpty {
                            let recovery = DevicePatchService.restorePendingOriginals(
                                reconnect: true,
                                projectIDs: peerProjectIDs
                            )
                            guard recovery.failures.isEmpty, recovery.remainingIDs.isEmpty else {
                                throw PatchPackageError.restoreFailed
                            }
                            restored.formUnion(sameCategoryPeers.map(\.id))
                        }

                        guard let library = PatchProjectLibrary.load()
                            .first(where: { $0.packageURL.lastPathComponent == filename }),
                              var project = library.project else {
                            return ("ERRO — O PATCH AINDA NÃO ESTÁ PRONTO. TENTE NOVAMENTE.", false, restored)
                        }
                        project.id = library.uniqueID
                        _ = try DevicePatchService.apply(project: project)
                        return ("CONCLUÍDO", true, restored)
                    } catch {
                        return ("ERRO — \(error.localizedDescription)", wasOn, restored)
                    }
                }.value
                message = result.0
                resultOn = result.1
                restoredPeerIDs = result.2
            }

            self.enabledStateSyncRevision &+= 1
            var updatedEnabledIDs = self.enabledIDs
            for peerID in restoredPeerIDs { updatedEnabledIDs.remove(peerID) }
            if resultOn { updatedEnabledIDs.insert(itemID) }
            else { updatedEnabledIDs.remove(itemID) }
            self.enabledIDs = updatedEnabledIDs
            self.activeID = nil
            onMain(message)
        }
    }

    // MARK: - AFC Fallback Accessors
    // Used by KernelExploit.run() when falling back to AFC on iOS 27+.

    func currentPatchData() -> Data? {
        guard let item = items.first(where: { readyFilenames.contains($0.localFilename) }) ?? items.first else { return nil }
        let localURL = cacheDir.appendingPathComponent(item.localFilename)
        return try? PatchProjectLibrary.readPackage(at: localURL)
    }

    func currentPatchName() -> String? {
        guard let item = items.first(where: { readyFilenames.contains($0.localFilename) }) ?? items.first else { return nil }
        return item.name
    }
}
