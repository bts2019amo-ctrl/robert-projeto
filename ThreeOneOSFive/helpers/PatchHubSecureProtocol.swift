import CryptoKit
import Foundation
import Security

struct PatchHubSecureSession: Sendable {
    let sessionID: String
    let sessionToken: String
    let key: Data
    let deviceIDHash: String
    let expiresAt: Int64
}

struct PatchHubEncryptedPassword: Codable, Sendable {
    let nonce: String
    let ciphertext: String
    let tag: String
}

struct PatchHubPackageManifest: Codable, Sendable {
    let version: Int
    let keyId: String
    let patchId: String
    let sessionId: String
    let deviceIdHash: String
    let clientNonce: String
    let issuedAt: Int64
    let expiresAt: Int64
    let ticketToken: String
    let packageSize: Int
    let packageSha256: String
    let packageFormatVersion: Int
    let isPasswordProtected: Bool
    let ciphertextSize: Int
    let ciphertextSha256: String
    let nonce: String
    let aad: String
    let encryptedPassword: PatchHubEncryptedPassword?
}

struct PatchHubSignedEnvelope: Codable, Sendable {
    let payload: String
    let signature: String
}

private struct PatchHubSessionPayload: Decodable {
    let version: Int
    let keyId: String
    let sessionId: String
    let sessionToken: String
    let deviceIdHash: String
    let clientNonce: String
    let serverNonce: String
    let expiresAt: Int64
    let ephemeralPublicKey: String
    let wrapNonce: String
    let wrappedSessionKey: String
    let wrapTag: String
}

private struct PatchHubManifestRequest: Encodable {
    let clientNonce: String
}

private struct PatchHubSessionRequest: Encodable {
    let devicePublicKey: String
    let clientNonce: String
}

enum PatchHubSecureProtocol {
    static let keyID = "patchhub-ed25519-v1"
    private static let pinnedPublicKeyBase64 = "A5dB9symJKBPenU2HgqPM08usvwb9Cl4+W2od1UVVKY="
    private static let maxClockSkew: Int64 = 60
    private static let maxTicketLifetime: Int64 = 300
    private static let packageLimit = 25 * 1024 * 1024

    static func establishSession(clientKey: String, deviceID: String) async throws -> PatchHubSecureSession {
        guard !clientKey.isEmpty, !deviceID.isEmpty else { throw SecureProtocolError.invalidSession }
        let devicePrivateKey = try PatchKeyStore.deviceKeyAgreementPrivateKey()
        let clientNonce = base64URLEncode(try randomData(count: 32))
        let body = try JSONEncoder().encode(PatchHubSessionRequest(
            devicePublicKey: base64URLEncode(devicePrivateKey.publicKey.x963Representation),
            clientNonce: clientNonce
        ))
        let url = endpoint("api", "mobile", "session")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(clientKey)", forHTTPHeaderField: "Authorization")
        request.setValue(deviceID, forHTTPHeaderField: "X-PatchHub-Device-Id")
        let transport = FilzaLicense.hostBoundSession(allowedHost: FilzaLicense.patchHubBaseURL.host ?? "painel.proxysystem.org")
        defer { transport.invalidateAndCancel() }
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse,
              http.url?.scheme?.lowercased() == "https",
              http.url?.host?.lowercased() == FilzaLicense.patchHubBaseURL.host?.lowercased() else {
            throw SecureProtocolError.serverRejected
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 { throw SecureProtocolError.licenseRejected }
            throw SecureProtocolError.serverRejected
        }
        let envelope = try JSONDecoder().decode(PatchHubSignedEnvelope.self, from: data)
        let signedBytes = try verify(envelope)
        let payload = try JSONDecoder().decode(PatchHubSessionPayload.self, from: signedBytes)
        let now = Int64(Date().timeIntervalSince1970)
        let expectedDeviceHash = sha256(Data(deviceID.utf8))
        guard payload.version == 1,
              payload.keyId == keyID,
              payload.deviceIdHash == expectedDeviceHash,
              payload.clientNonce == clientNonce,
              payload.sessionId.count >= 16,
              payload.expiresAt > now,
              payload.expiresAt <= now + 3_600 else {
            throw SecureProtocolError.invalidSession
        }
        let token = try base64URLDecode(payload.sessionToken)
        let serverNonce = try base64URLDecode(payload.serverNonce)
        guard token.count == 32, serverNonce.count == 32 else { throw SecureProtocolError.invalidSession }
        let remotePublicBytes = try base64URLDecode(payload.ephemeralPublicKey)
        let remotePublicKey = try P256.KeyAgreement.PublicKey(x963Representation: remotePublicBytes)
        let sharedSecret = try devicePrivateKey.sharedSecretFromKeyAgreement(with: remotePublicKey)
        let info = Data("PatchHub/session/v1|\(payload.sessionId)|\(deviceID)|\(clientNonce)".utf8)
        let wrappingKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: serverNonce,
            sharedInfo: info,
            outputByteCount: 32
        )
        let wrapNonce = try base64URLDecode(payload.wrapNonce)
        let wrappedKey = try base64URLDecode(payload.wrappedSessionKey)
        let wrapTag = try base64URLDecode(payload.wrapTag)
        guard wrapNonce.count == 12, wrappedKey.count == 32, wrapTag.count == 16 else {
            throw SecureProtocolError.invalidSession
        }
        let wrapAAD = Data("PatchHub/session-key/v1|\(payload.sessionId)|\(deviceID)|\(clientNonce)|\(payload.serverNonce)|\(payload.expiresAt)".utf8)
        let sessionKey = try openAESGCM(
            nonce: wrapNonce,
            ciphertext: wrappedKey,
            tag: wrapTag,
            key: wrappingKey,
            aad: wrapAAD
        )
        guard sessionKey.count == 32 else { throw SecureProtocolError.invalidSession }
        return PatchHubSecureSession(
            sessionID: payload.sessionId,
            sessionToken: payload.sessionToken,
            key: sessionKey,
            deviceIDHash: expectedDeviceHash,
            expiresAt: payload.expiresAt
        )
    }

    static func requestManifest(
        for item: FilzaLicense.CatalogItem,
        clientKey: String,
        deviceID: String,
        session: PatchHubSecureSession
    ) async throws -> (manifest: PatchHubPackageManifest, signedEnvelope: PatchHubSignedEnvelope) {
        guard item.secureTransportVersion == 2,
              validRouteID(item.id),
              session.expiresAt > Int64(Date().timeIntervalSince1970),
              session.deviceIDHash == sha256(Data(deviceID.utf8)) else {
            throw SecureProtocolError.legacyPatch
        }
        let clientNonce = base64URLEncode(try randomData(count: 32))
        let body = try JSONEncoder().encode(PatchHubManifestRequest(clientNonce: clientNonce))
        var request = URLRequest(url: endpoint("api", "mobile", "patches", item.id, "manifest"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        addSessionHeaders(to: &request, clientKey: clientKey, deviceID: deviceID, session: session)
        let transport = FilzaLicense.hostBoundSession(allowedHost: FilzaLicense.patchHubBaseURL.host ?? "painel.proxysystem.org")
        defer { transport.invalidateAndCancel() }
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse,
              http.url?.scheme?.lowercased() == "https",
              http.url?.host?.lowercased() == FilzaLicense.patchHubBaseURL.host?.lowercased() else {
            throw SecureProtocolError.serverRejected
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 { throw SecureProtocolError.licenseRejected }
            if http.statusCode == 409 { throw SecureProtocolError.legacyPatch }
            throw SecureProtocolError.serverRejected
        }
        let envelope = try JSONDecoder().decode(PatchHubSignedEnvelope.self, from: data)
        let payloadBytes = try verify(envelope)
        let manifest = try JSONDecoder().decode(PatchHubPackageManifest.self, from: payloadBytes)
        try validateManifest(manifest, item: item, session: session, deviceID: deviceID, expectedNonce: clientNonce)
        return (manifest, envelope)
    }

    static func downloadCiphertext(
        manifest: PatchHubPackageManifest,
        item: FilzaLicense.CatalogItem,
        clientKey: String,
        deviceID: String,
        session: PatchHubSecureSession
    ) async throws -> Data {
        guard validRouteID(item.id) else { throw SecureProtocolError.invalidManifest }
        var request = URLRequest(url: endpoint("api", "mobile", "patches", item.id, "download"))
        request.httpMethod = "GET"
        request.timeoutInterval = 120
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        addSessionHeaders(to: &request, clientKey: clientKey, deviceID: deviceID, session: session)
        request.setValue(manifest.ticketToken, forHTTPHeaderField: "X-PatchHub-Download-Ticket")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 600
        let transport = URLSession(
            configuration: configuration,
            delegate: HostBoundRedirectDelegate(allowedHost: FilzaLicense.patchHubBaseURL.host ?? "painel.proxysystem.org"),
            delegateQueue: nil
        )
        let temporaryURL: URL
        let response: URLResponse
        do {
            (temporaryURL, response) = try await transport.download(for: request)
        } catch {
            transport.invalidateAndCancel()
            throw error
        }
        defer {
            try? FileManager.default.removeItem(at: temporaryURL)
            transport.invalidateAndCancel()
        }
        guard let http = response as? HTTPURLResponse,
              http.url?.scheme?.lowercased() == "https",
              http.url?.host?.lowercased() == FilzaLicense.patchHubBaseURL.host?.lowercased() else {
            throw SecureProtocolError.serverRejected
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 { throw SecureProtocolError.licenseRejected }
            throw SecureProtocolError.serverRejected
        }
        let bytes = try Data(contentsOf: temporaryURL, options: .mappedIfSafe)
        guard bytes.count == manifest.ciphertextSize,
              bytes.count >= 16,
              sha256(bytes) == manifest.ciphertextSha256.lowercased() else {
            throw SecureProtocolError.hashMismatch
        }
        return bytes
    }

    static func decryptPackage(_ bytes: Data, manifest: PatchHubPackageManifest, session: PatchHubSecureSession) throws -> Data {
        guard bytes.count >= 16, manifest.nonce.count > 0 else { throw SecureProtocolError.invalidManifest }
        let nonce = try base64URLDecode(manifest.nonce)
        let tag = Data(bytes.suffix(16))
        let ciphertext = Data(bytes.dropLast(16))
        guard nonce.count == 12,
              manifest.aad == "PatchHub/package/v1|\(manifest.patchId)|\(manifest.sessionId)|\(manifest.clientNonce)" else {
            throw SecureProtocolError.invalidManifest
        }
        let plaintext = try openAESGCM(
            nonce: nonce,
            ciphertext: ciphertext,
            tag: tag,
            key: SymmetricKey(data: session.key),
            aad: Data(manifest.aad.utf8)
        )
        guard plaintext.count == manifest.packageSize,
              sha256(plaintext) == manifest.packageSha256.lowercased() else {
            throw SecureProtocolError.hashMismatch
        }
        return plaintext
    }

    static func decryptPackagePassword(_ manifest: PatchHubPackageManifest, session: PatchHubSecureSession) throws -> String? {
        guard manifest.isPasswordProtected else {
            guard manifest.encryptedPassword == nil else { throw SecureProtocolError.invalidManifest }
            return nil
        }
        guard let box = manifest.encryptedPassword else { throw SecureProtocolError.invalidManifest }
        let aad = Data("PatchHub/password/v1|\(manifest.patchId)|\(manifest.sessionId)|\(manifest.clientNonce)".utf8)
        let passwordData = try openAESGCM(
            nonce: base64URLDecode(box.nonce),
            ciphertext: base64URLDecode(box.ciphertext),
            tag: base64URLDecode(box.tag),
            key: SymmetricKey(data: session.key),
            aad: aad
        )
        guard let password = String(data: passwordData, encoding: .utf8),
              !password.isEmpty,
              password.utf8.count <= 4096 else { throw SecureProtocolError.invalidManifest }
        return password
    }

    static func receiptData(for envelope: PatchHubSignedEnvelope) throws -> Data {
        try JSONEncoder().encode(envelope)
    }

    static func verifyCachedPackage(
        receiptData: Data,
        item: FilzaLicense.CatalogItem,
        deviceID: String,
        packageData: Data
    ) -> Bool {
        guard item.secureTransportVersion == 2,
              let envelope = try? JSONDecoder().decode(PatchHubSignedEnvelope.self, from: receiptData),
              let payloadData = try? verify(envelope),
              let manifest = try? JSONDecoder().decode(PatchHubPackageManifest.self, from: payloadData) else { return false }
        guard manifest.version == 1,
              manifest.keyId == keyID,
              manifest.patchId == item.id,
              manifest.deviceIdHash == sha256(Data(deviceID.utf8)),
              manifest.packageSize == packageData.count,
              manifest.packageSha256.lowercased() == sha256(packageData),
              manifest.packageSize == item.packageSize,
              manifest.packageSha256.lowercased() == item.packageSha256?.lowercased(),
              manifest.packageFormatVersion == item.packageFormatVersion,
              manifest.isPasswordProtected == item.isPasswordProtected else { return false }
        return true
    }

    static func verify(_ envelope: PatchHubSignedEnvelope) throws -> Data {
        let payload = try base64URLDecode(envelope.payload)
        let signature = try base64URLDecode(envelope.signature)
        guard let publicData = Data(base64Encoded: pinnedPublicKeyBase64),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicData),
              publicKey.isValidSignature(signature, for: payload) else {
            throw SecureProtocolError.signatureInvalid
        }
        return payload
    }

    static func validateManifest(
        _ manifest: PatchHubPackageManifest,
        item: FilzaLicense.CatalogItem,
        session: PatchHubSecureSession,
        deviceID: String,
        expectedNonce: String
    ) throws {
        let now = Int64(Date().timeIntervalSince1970)
        let deviceHash = sha256(Data(deviceID.utf8))
        let packageHash = manifest.packageSha256.lowercased()
        let ciphertextHash = manifest.ciphertextSha256.lowercased()
        let ticketIs32Bytes = (try? base64URLDecode(manifest.ticketToken).count) == 32
        guard manifest.version == 1,
              manifest.keyId == keyID,
              manifest.patchId == item.id,
              manifest.sessionId == session.sessionID,
              manifest.deviceIdHash == deviceHash,
              manifest.clientNonce == expectedNonce,
              manifest.issuedAt <= now + maxClockSkew,
              manifest.issuedAt >= now - maxTicketLifetime - maxClockSkew,
              manifest.expiresAt > now,
              manifest.expiresAt <= now + maxTicketLifetime,
              manifest.expiresAt <= session.expiresAt,
              manifest.expiresAt > manifest.issuedAt,
              manifest.expiresAt - manifest.issuedAt <= maxTicketLifetime,
              ticketIs32Bytes,
              manifest.packageSize == item.packageSize,
              manifest.packageSize > 0,
              manifest.packageSize <= packageLimit,
              packageHash.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              packageHash == item.packageSha256?.lowercased(),
              manifest.packageFormatVersion == item.packageFormatVersion,
              (1...3).contains(manifest.packageFormatVersion),
              manifest.isPasswordProtected == item.isPasswordProtected,
              manifest.ciphertextSize == manifest.packageSize + 16,
              manifest.ciphertextSha256.count == 64,
              ciphertextHash.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              manifest.nonce.count >= 16,
              manifest.aad == "PatchHub/package/v1|\(manifest.patchId)|\(manifest.sessionId)|\(manifest.clientNonce)",
              manifest.isPasswordProtected == (manifest.encryptedPassword != nil) else {
            throw SecureProtocolError.invalidManifest
        }
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecode(_ value: String) throws -> Data {
        let normalized = value.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padded = normalized + String(repeating: "=", count: (4 - normalized.count % 4) % 4)
        guard let data = Data(base64Encoded: padded) else { throw SecureProtocolError.invalidManifest }
        return data
    }

    private static func randomData(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        guard status == errSecSuccess else { throw SecureProtocolError.invalidSession }
        return data
    }

    private static func endpoint(_ components: String...) -> URL {
        components.reduce(FilzaLicense.patchHubBaseURL) { $0.appendingPathComponent($1) }
    }

    private static func validRouteID(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z0-9._-]{1,128}$", options: .regularExpression) != nil
    }

    private static func addSessionHeaders(
        to request: inout URLRequest,
        clientKey: String,
        deviceID: String,
        session: PatchHubSecureSession
    ) {
        request.setValue("Bearer \(clientKey)", forHTTPHeaderField: "Authorization")
        request.setValue(deviceID, forHTTPHeaderField: "X-PatchHub-Device-Id")
        request.setValue(session.sessionID, forHTTPHeaderField: "X-PatchHub-Session-Id")
        request.setValue(session.sessionToken, forHTTPHeaderField: "X-PatchHub-Session-Token")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    }

    private static func openAESGCM(
        nonce: Data,
        ciphertext: Data,
        tag: Data,
        key: SymmetricKey,
        aad: Data
    ) throws -> Data {
        guard nonce.count == 12, tag.count == 16 else { throw SecureProtocolError.invalidManifest }
        let sealedBox = try AES.GCM.SealedBox(
            nonce: AES.GCM.Nonce(data: nonce),
            ciphertext: ciphertext,
            tag: tag
        )
        return try AES.GCM.open(sealedBox, using: key, authenticating: aad)
    }
}

enum SecureProtocolError: Error {
    case signatureInvalid
    case invalidSession
    case invalidManifest
    case serverRejected
    case licenseRejected
    case legacyPatch
    case hashMismatch
}
