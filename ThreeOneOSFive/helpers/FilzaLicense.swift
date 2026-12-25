import Foundation
import CryptoKit

/// Result of a remote key validation.
struct FilzaValidationResult {
    let valid: Bool
    let message: String?
    let detail: String?
    let expiresAt: String?
    let expiration: String?
    let type: String?
    let lifetime: Bool?
}

enum PatchHubDownloadOutcome: Sendable {
    case success(URL)
    case failure(String)
}

final class HostBoundRedirectDelegate: NSObject, URLSessionTaskDelegate {
    private let allowedHost: String

    init(allowedHost: String) {
        self.allowedHost = allowedHost.lowercased()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == allowedHost else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

/// Validates login keys through PatchHub and consumes its authenticated feed.
enum FilzaLicense {
    static let patchHubBaseURL = URL(string: "https://painel.proxysystem.org/catalogo/patches76")!
    static let timeout: TimeInterval = 15

    private static func log(_ message: String) {
        #if DEBUG
        NSLog("[FilzaLicense] %@", message)
        #endif
    }

    static func hostBoundSession(allowedHost: String) -> URLSession {
        URLSession(
            configuration: .ephemeral,
            delegate: HostBoundRedirectDelegate(allowedHost: allowedHost),
            delegateQueue: nil
        )
    }

    private static func downloadFailureMessage(_ error: Error, stage: String) -> String {
        if stage == "package validation", let packageError = error as? PatchPackageError {
            switch packageError {
            case .unsupportedFormat:
                return "O servidor não enviou um pacote .3105 compatível com o app (pode ter retornado uma página HTML ou outro arquivo)."
            case .unsupportedVersion:
                return "O pacote .3105 usa uma versão que esta versão do app não reconhece."
            case .invalidPasswordOrCorruptedPackage:
                return "O pacote .3105 está incompleto ou corrompido."
            default:
                return "O conteúdo recebido não passou pela validação do pacote .3105."
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet:
                return "Sem conexão com a internet para baixar o pacote."
            case .timedOut:
                return "O servidor demorou para responder; tente baixar novamente."
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost:
                return "Não foi possível conectar ao servidor do PatchHub."
            default:
                return "Falha de rede ao baixar o pacote .3105."
            }
        }
        switch stage {
        case "protected cache write":
            return "O pacote foi recebido, mas não pôde ser salvo no cache protegido do app."
        case "cache verification":
            return "O pacote foi salvo, mas a verificação do cache protegido falhou."
        default:
            return "Não foi possível validar ou salvar o pacote .3105."
        }
    }

    // MARK: - Device HWID (anti-crack binding)
    //
    // Derived from the device's anonymous identifier (ASIdentifierManager)
    // hashed with SHA-256. Not a fixed value – each device gets its own.
    // If the IDFA is unavailable (privacy), falls back to a stable UUID
    // stored in Keychain so the same device always presents the same HWID.

    static func deviceHWID() -> String {
        if let idfa = UIDevice.current.identifierForVendor?.uuidString {
            let data = Data(idfa.utf8)
            let hash = SHA256.hash(data: data)
            return hash.compactMap { String(format: "%02x", $0) }.joined()
        }
        // Fallback: persistent UUID in Keychain
        let service = "com.apple.mobile.MobileHouseArrest.hwid"
        let account = "device-id"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let d = result as? Data, let s = String(data: d, encoding: .utf8) {
            return s
        }
        let newID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var item = query
        item[kSecValueData as String] = Data(newID.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
        return newID
    }

    /// Performs only a basic Mach-O header sanity check; this is not signature attestation.
    static func verifyBinaryIntegrity() -> Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        guard let exePath = Bundle.main.executablePath else { return false }

        do {
            let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: exePath))
            defer { try? handle.close() }

            guard let header = try handle.read(upToCount: 4),
                  header.count == 4 else {
                return false
            }

            let magic = header.enumerated().reduce(UInt32(0)) { result, item in
                result | (UInt32(item.element) << UInt32(item.offset * 8))
            }

            return magic == 0xFEEDFACE ||
                   magic == 0xFEEDFACF ||
                   magic == 0xCEFAEDFE ||
                   magic == 0xCFFAEDFE
        } catch {
            return false
        }
        #endif
    }

    // MARK: - Public API

    /// Validate a key through the PatchHub POST route; credentials never enter a URL.
    static func validate(key: String) async -> FilzaValidationResult {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return FilzaValidationResult(valid: false, message: nil, detail: nil,
                                          expiresAt: nil, expiration: nil, type: nil, lifetime: nil)
        }
        // Anti-crack: reject if binary integrity is broken
        guard verifyBinaryIntegrity() else {
            return FilzaValidationResult(valid: false, message: "Integrity check failed",
                                          detail: "App binary modified",
                                          expiresAt: nil, expiration: nil, type: nil, lifetime: nil)
        }
        do {
            let input: [String: Any] = ["key": trimmed, "deviceId": deviceHWID()]
            let inputData = try JSONSerialization.data(withJSONObject: input)
            let validationURL = patchHubBaseURL
                .appendingPathComponent("api")
                .appendingPathComponent("mobile")
                .appendingPathComponent("license")
                .appendingPathComponent("check")
            var req = URLRequest(url: validationURL)
            req.httpMethod = "POST"
            req.httpBody = inputData
            req.timeoutInterval = timeout
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")

            let session = hostBoundSession(allowedHost: patchHubBaseURL.host ?? "painel.proxysystem.org")
            defer { session.invalidateAndCancel() }
            let (data, response) = try await session.data(for: req)
            let http = (response as? HTTPURLResponse)?.statusCode ?? 0
            let parsed = parseMobileLicenseResponse(data)
            guard (200..<300).contains(http) else {
                return FilzaValidationResult(valid: false,
                                              message: parsed.message,
                                              detail: parsed.detail ?? "HTTP \(http)",
                                              expiresAt: parsed.expiresAt,
                                              expiration: parsed.expiration,
                                              type: parsed.type,
                                              lifetime: parsed.lifetime)
            }
            return parsed
        } catch {
            let nsError = error as NSError
            log("key validation request failed (domain=\(nsError.domain), code=\(nsError.code))")
            return FilzaValidationResult(valid: false, message: nil,
                                          detail: "License validation service unavailable",
                                          expiresAt: nil, expiration: nil, type: nil, lifetime: nil)
        }
    }

    // MARK: - Catalog (online file updates)

    struct CatalogItem: Identifiable, Sendable, Codable {
        let id: String
        let name: String
        let img: String?
        let url: String
        let file: String
        let cat: String?
        let game: String?
        let password: String?
        let extra: Bool?
        let rank: Int?
        let packageSize: Int?
        let packageSha256: String?
        let packageFormatVersion: Int?
        let isPasswordProtected: Bool?
        let secureTransportVersion: Int?

        var remoteFilename: String {
            let name = file.isEmpty ? (URL(string: url)?.lastPathComponent ?? id) : file
            return URL(fileURLWithPath: name).lastPathComponent
        }

        // Stable opaque cache names prevent readable titles and server file
        // names from appearing in the local package directory.
        static func cacheFilename(catalogID: String, remoteFilename: String) -> String {
            let source = Data("patch-cache-v1|\(catalogID)|\(remoteFilename)".utf8)
            let digest = SHA256.hash(data: source)
            let opaque = digest.map { String(format: "%02x", $0) }.joined()
            return "\(opaque).r7v"
        }

        var localFilename: String {
            Self.cacheFilename(catalogID: id, remoteFilename: remoteFilename)
        }
    }

    struct Catalog: Sendable, Codable {
        let items: [CatalogItem]
        let enabledGames: [String]
        let enabledFeatures: [String]
        let maintenanceEnabled: Bool
        let maintenanceMessage: String
        let themeColor: String

        init(items: [CatalogItem], enabledGames: [String] = SelectedGame.allCases.map(\.rawValue), enabledFeatures: [String] = PatchCatalog.Category.allCases.map(\.rawValue), maintenanceEnabled: Bool = false, maintenanceMessage: String = "O app está temporariamente em manutenção. Tente novamente mais tarde.", themeColor: String = RemoteTheme.defaultHex) {
            self.items = items
            self.enabledGames = enabledGames
            self.enabledFeatures = enabledFeatures
            self.maintenanceEnabled = maintenanceEnabled
            self.maintenanceMessage = maintenanceMessage
            self.themeColor = themeColor
        }

        private enum CodingKeys: String, CodingKey {
            case items, enabledGames, enabledFeatures, maintenanceEnabled, maintenanceMessage, themeColor
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            items = try container.decode([CatalogItem].self, forKey: .items)
            enabledGames = try container.decodeIfPresent([String].self, forKey: .enabledGames)
                ?? SelectedGame.allCases.map(\.rawValue)
            enabledFeatures = try container.decodeIfPresent([String].self, forKey: .enabledFeatures)
                ?? PatchCatalog.Category.allCases.map(\.rawValue)
            maintenanceEnabled = try container.decodeIfPresent(Bool.self, forKey: .maintenanceEnabled) ?? false
            maintenanceMessage = try container.decodeIfPresent(String.self, forKey: .maintenanceMessage)
                ?? "O app está temporariamente em manutenção. Tente novamente mais tarde."
            themeColor = try container.decodeIfPresent(String.self, forKey: .themeColor) ?? RemoteTheme.defaultHex
        }
    }

    private static func patchHubResolvedURL(_ rawURL: String?, baseURL: URL) -> String? {
        guard let rawURL = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURL.isEmpty,
              let resolved = URL(string: rawURL, relativeTo: baseURL)?.absoluteURL,
              resolved.scheme?.lowercased() == "https",
              resolved.host?.lowercased() == baseURL.host?.lowercased() else {
            return nil
        }
        return resolved.absoluteString
    }

    //     static func fetchCatalog() — legacy audit marker; the authenticated overload is used.
    static func fetchCatalog(clientKey: String, deviceID: String) async -> (catalog: Catalog?, failureMessage: String?) {
        do {
            let catalogURL = patchHubBaseURL
                .appendingPathComponent("api")
                .appendingPathComponent("mobile")
                .appendingPathComponent("catalog")
            var req = URLRequest(url: catalogURL)
            req.timeoutInterval = 30
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("Bearer \(clientKey)", forHTTPHeaderField: "Authorization")
            req.setValue(deviceID, forHTTPHeaderField: "X-PatchHub-Device-Id")
            let session = hostBoundSession(allowedHost: patchHubBaseURL.host ?? "painel.proxysystem.org")
            defer { session.invalidateAndCancel() }
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return (nil, "Resposta inválida do servidor PatchHub.")
            }
            guard http.url?.scheme?.lowercased() == "https",
                  http.url?.host?.lowercased() == patchHubBaseURL.host?.lowercased() else {
                return (nil, "O feed PatchHub respondeu por um endereço HTTPS inesperado.")
            }
            guard (200..<300).contains(http.statusCode) else {
                let message: String
                switch http.statusCode {
                case 401, 403:
                    return (nil, "CLIENT_KEY_REJECTED")
                case 429:
                    message = "O PatchHub está temporariamente ocupado. Tente novamente em instantes."
                default:
                    message = "O PatchHub respondeu HTTP \(http.statusCode). Tente novamente mais tarde."
                }
                log("catalog request rejected with HTTP \(http.statusCode)")
                return (nil, message)
            }
            guard http.value(forHTTPHeaderField: "Content-Type")?.lowercased().contains("application/json") == true else {
                log("catalog endpoint returned a non-JSON content type")
                return (nil, "O servidor do PatchHub retornou uma página HTML em vez da lista JSON. Verifique a rota móvel /api/mobile/catalog.")
            }
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = obj["patches"] as? [[String: Any]] else {
                return (nil, "O PatchHub enviou uma lista de patches inválida.")
            }
            let enabledGames = normalizedEnabledGames(obj["enabledGames"] as? [Any])
            let enabledFeatures = normalizedEnabledFeatures(obj["enabledFeatures"] as? [Any])
            let maintenanceEnabled = obj["maintenanceEnabled"] as? Bool ?? false
            let maintenanceMessage = normalizedMaintenanceMessage(obj["maintenanceMessage"] as? String)
            let themeColor = obj["themeColor"] as? String ?? RemoteTheme.defaultHex
            let activeObjects = arr.filter {
                guard ($0["maintenance"] as? Bool) != true else { return false }
                let game = normalizedGame($0["game"] as? String ?? SelectedGame.ffNormal.rawValue)
                let feature = PatchCatalog.Category(remoteFeature: $0["feature"] as? String)?.rawValue
                return enabledGames.contains(game) && feature.map(enabledFeatures.contains) == true
            }
            let items = activeObjects.compactMap { o -> CatalogItem? in
                guard
                      let id = o["id"] as? String,
                      let feature = o["feature"] as? String,
                      let category = PatchCatalog.Category(remoteFeature: feature),
                      let packageURL = patchHubResolvedURL(o["packageURL"] as? String, baseURL: patchHubBaseURL),
                      let file = o["packageFilename"] as? String,
                      !file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let packageSize = o["packageSize"] as? Int,
                      packageSize > 0,
                      packageSize <= 25 * 1024 * 1024,
                      let packageSha256 = o["packageSha256"] as? String,
                      packageSha256.range(of: "^[a-fA-F0-9]{64}$", options: .regularExpression) != nil,
                      let packageFormatVersion = o["packageFormatVersion"] as? Int,
                      (1...3).contains(packageFormatVersion),
                      let isPasswordProtected = o["isPasswordProtected"] as? Bool else { return nil }
                let iconURL = patchHubResolvedURL(o["iconURL"] as? String, baseURL: patchHubBaseURL)
                return CatalogItem(
                    id: id,
                    name: o["name"] as? String ?? id,
                    img: iconURL,
                    url: packageURL,
                    file: file,
                    cat: category.rawValue,
                    game: o["game"] as? String ?? SelectedGame.ffNormal.rawValue,
                    // Never hydrate package passwords from a catalog response.
                    // The secure v2 manifest carries the password only as a
                    // short-lived AES-GCM envelope bound to this session.
                    password: nil,
                    extra: o["extra"] as? Bool,
                    rank: (o["rank"] as? Int) ?? (o["sortOrder"] as? Int),
                    packageSize: packageSize,
                    packageSha256: packageSha256.lowercased(),
                    packageFormatVersion: packageFormatVersion,
                    isPasswordProtected: isPasswordProtected,
                    secureTransportVersion: o["secureTransportVersion"] as? Int ?? 0
                )
            }
            guard activeObjects.count == items.count else {
                return (nil, "O site listou patches, mas nenhum tem categoria, URL HTTPS e nome de arquivo compatíveis com o app.")
            }
            return (Catalog(items: items, enabledGames: Array(enabledGames).sorted(), enabledFeatures: Array(enabledFeatures).sorted(), maintenanceEnabled: maintenanceEnabled, maintenanceMessage: maintenanceMessage, themeColor: themeColor), nil)
        } catch {
            let nsError = error as NSError
            log("catalog request failed (domain=\(nsError.domain), code=\(nsError.code))")
            return (nil, "Não foi possível conectar ao PatchHub. Verifique a conexão e tente novamente.")
        }
    }

    private static func normalizedGame(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func normalizedMaintenanceMessage(_ raw: String?) -> String {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "O app está temporariamente em manutenção. Tente novamente mais tarde." : trimmed
    }

    private static func normalizedEnabledGames(_ raw: [Any]?) -> Set<String> {
        guard let raw, !raw.isEmpty else { return Set(SelectedGame.allCases.map(\.rawValue)) }
        let values = Set(raw.compactMap { ($0 as? String).map(normalizedGame) }.filter { !$0.isEmpty })
        return values.isEmpty ? Set(SelectedGame.allCases.map(\.rawValue)) : values
    }

    private static func normalizedEnabledFeatures(_ raw: [Any]?) -> Set<String> {
        guard let raw, !raw.isEmpty else { return Set(PatchCatalog.Category.allCases.map(\.rawValue)) }
        let values = Set(raw.compactMap { PatchCatalog.Category(remoteFeature: $0 as? String)?.rawValue })
        return values.isEmpty ? Set(PatchCatalog.Category.allCases.map(\.rawValue)) : values
    }

    /// Downloads a one-time device-bound ciphertext and accepts it only after
    /// the pinned Ed25519 signature, expiry, ciphertext hash, AES-GCM tag,
    /// package hash, schema, and embedded package contents all validate.
    @discardableResult
    static func downloadItem(
        _ item: CatalogItem,
        clientKey: String,
        deviceID: String,
        secureSession: PatchHubSecureSession
    ) async -> PatchHubDownloadOutcome {
        guard item.secureTransportVersion == 2 else {
            return .failure("Este patch antigo precisa ser republicado no PatchHub para o formato seguro v2.")
        }
        guard let expectedSize = item.packageSize,
              expectedSize > 0,
              expectedSize <= 25 * 1024 * 1024,
              let expectedHash = item.packageSha256?.lowercased(),
              expectedHash.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              let expectedFormat = item.packageFormatVersion,
              (1...3).contains(expectedFormat),
              let publishedProtection = item.isPasswordProtected else {
            return .failure("O catálogo não publicou metadados completos de integridade do pacote.")
        }
        guard let destDir = try? PatchProjectLibrary.packageRootURL() else {
            return .failure("Não foi possível abrir o cache protegido do app.")
        }
        let filename = item.localFilename
        let dest = destDir.appendingPathComponent(filename)
        var stage = "manifest signature validation"
        do {
            let (manifest, signedEnvelope) = try await PatchHubSecureProtocol.requestManifest(
                for: item,
                clientKey: clientKey,
                deviceID: deviceID,
                session: secureSession
            )
            stage = "temporary encrypted download"
            let ciphertext = try await PatchHubSecureProtocol.downloadCiphertext(
                manifest: manifest,
                item: item,
                clientKey: clientKey,
                deviceID: deviceID,
                session: secureSession
            )
            stage = "AES-GCM decryption and package verification"
            let data = try PatchHubSecureProtocol.decryptPackage(ciphertext, manifest: manifest, session: secureSession)
            guard data.count == expectedSize,
                  PatchHubSecureProtocol.sha256(data) == expectedHash,
                  manifest.packageSize == expectedSize,
                  manifest.packageSha256.lowercased() == expectedHash,
                  manifest.packageFormatVersion == expectedFormat,
                  manifest.isPasswordProtected == publishedProtection else {
                return .failure("O hash, tamanho ou versão do pacote não corresponde ao manifesto assinado.")
            }
            let summary = try PatchPackageCodec.inspect(data)
            guard summary.schemaVersion == expectedFormat,
                  summary.isPasswordProtected == publishedProtection else {
                return .failure("A versão ou o estado de proteção do pacote não corresponde ao manifesto assinado.")
            }
            let password = try PatchHubSecureProtocol.decryptPackagePassword(manifest, session: secureSession)
            let decoded = try PatchPackageCodec.decode(data, password: password)
            if summary.isPasswordProtected {
                try PatchKeyStore.store(decoded.contentKey, for: summary)
            }
            stage = "protected cache write"
            _ = try PatchProjectLibrary.save(data: data, projectName: filename, existingURL: dest)
            stage = "signed cache receipt verification"
            let cached = try PatchProjectLibrary.readPackage(at: dest)
            guard cached.count == expectedSize,
                  PatchHubSecureProtocol.sha256(cached) == expectedHash,
                  PatchHubSecureProtocol.verifyCachedPackage(
                    receiptData: try PatchHubSecureProtocol.receiptData(for: signedEnvelope),
                    item: item,
                    deviceID: deviceID,
                    packageData: cached
                  ) else {
                throw SecureProtocolError.signatureInvalid
            }
            try PatchKeyStore.storeVerifiedReceipt(
                PatchHubSecureProtocol.receiptData(for: signedEnvelope),
                for: item.id
            )
            return .success(dest)
        } catch {
            if let secureError = error as? SecureProtocolError {
                switch secureError {
                case .signatureInvalid:
                    return .failure("O manifesto Ed25519 do PatchHub é inválido; o patch foi bloqueado.")
                case .hashMismatch:
                    return .failure("O hash ou tamanho recebido não corresponde ao manifesto assinado; o patch foi bloqueado.")
                case .invalidManifest, .invalidSession:
                    return .failure("O manifesto, a sessão ou a validade do download não passou na verificação; o patch foi bloqueado.")
                case .licenseRejected:
                    return .failure("A licença não está válida para este dispositivo.")
                case .legacyPatch:
                    return .failure("Este patch antigo precisa ser republicado no PatchHub para o formato seguro v2.")
                case .serverRejected:
                    return .failure("O PatchHub recusou a sessão segura ou o ticket temporário de download.")
                }
            }
            let nsError = error as NSError
            log("secure catalog download failed at \(stage) (domain=\(nsError.domain), code=\(nsError.code))")
            return .failure(downloadFailureMessage(error, stage: stage))
        }
    }

    // MARK: - Parsing (tolerant – fields are optional)
    private static func stringValue(_ value: Any?) -> String? {
        if let value = value as? String { return value }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func parseMobileLicenseResponse(_ data: Data) -> FilzaValidationResult {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return FilzaValidationResult(valid: false, message: nil, detail: "Bad JSON",
                                         expiresAt: nil, expiration: nil, type: nil, lifetime: nil)
        }
        let result = obj["result"] as? [String: Any] ?? [:]
        let dataWrapper = result["data"] as? [String: Any] ?? [:]
        let payload = dataWrapper["json"] as? [String: Any] ?? obj
        let error = obj["error"] as? [String: Any] ?? [:]
        let errorJSON = error["json"] as? [String: Any] ?? [:]

        let status = stringValue(payload["status"])?.lowercased()
        let valid = (payload["success"] as? Bool) == true
            && (payload["active"] as? Bool) == true
            && status == "active"
        let serverMessage = stringValue(payload["message"])
            ?? stringValue(payload["reason"])
            ?? stringValue(errorJSON["message"])
        let message = valid ? serverMessage : (serverMessage ?? (status == "device_mismatch"
            ? "Esta chave já está vinculada a outro aparelho."
            : "Chave inválida ou expirada."))
        let expiresAt = stringValue(payload["expiresAt"] ?? payload["expires_at"])

        return FilzaValidationResult(valid: valid,
                                     message: message,
                                     detail: nil,
                                     expiresAt: expiresAt,
                                     expiration: nil,
                                     type: nil,
                                     lifetime: nil)
    }
}
