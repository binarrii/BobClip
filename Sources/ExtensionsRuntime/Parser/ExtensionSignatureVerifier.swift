import BobClipCore
import CryptoKit
import Foundation

/// Verifies `_Signature.plist` Ed25519 signatures on loaded extension bundles using CryptoKit.
public struct ExtensionSignatureVerifier: Sendable {
    public static let signatureFileName = "_Signature.plist"

    /// Optional map of trusted `keyIdentifier -> raw 32-byte Ed25519 public key`.
    public let trustedPublicKeysByID: [String: Data]
    /// Optional set of trusted raw 32-byte Ed25519 public keys.
    public let trustedRawPublicKeys: Set<Data>

    public init(
        trustedPublicKeysByID: [String: Data] = [:],
        trustedRawPublicKeys: Set<Data> = []
    ) {
        self.trustedPublicKeysByID = trustedPublicKeysByID
        self.trustedRawPublicKeys = trustedRawPublicKeys
    }

    /// Computes canonical SHA-256 manifest data over package files (excluding `_Signature.plist` and `.DS_Store`).
    public static func canonicalPayload(for files: [LoadedPackageFile]) -> Data {
        let filtered = files
            .filter { !$0.isDirectory }
            .filter { file in
                let name = (file.relativePath as NSString).lastPathComponent
                return name != signatureFileName && name != ".DS_Store" && !file.relativePath.hasPrefix("__MACOSX/")
            }
            .sorted { $0.relativePath < $1.relativePath }

        var lines: [String] = []
        lines.reserveCapacity(filtered.count)
        for file in filtered {
            let digestHex = SHA256.hash(data: file.data)
                .map { String(format: "%02x", $0) }
                .joined()
            lines.append("\(file.relativePath)\t\(file.data.count)\t\(digestHex)")
        }
        return Data(lines.joined(separator: "\n").utf8)
    }

    /// Creates an XML `_Signature.plist` payload signed by an Ed25519 private key.
    public static func createSignaturePlist(
        for files: [LoadedPackageFile],
        privateKey: Curve25519.Signing.PrivateKey,
        keyIdentifier: String? = nil,
        signedAt: Date = Date()
    ) throws -> Data {
        let payload = canonicalPayload(for: files)
        let signature = try privateKey.signature(for: payload)

        var plist: [String: Any] = [
            "Algorithm": "Ed25519",
            "Version": 1,
            "Signature": signature,
            "PublicKey": privateKey.publicKey.rawRepresentation,
            "SignedAt": signedAt
        ]
        if let keyIdentifier {
            plist["KeyID"] = keyIdentifier
        }
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    /// Verifies the `_Signature.plist` file inside `files`.
    public func verify(files: [LoadedPackageFile]) -> SignatureVerificationResult {
        guard let sigFile = files.first(where: {
            !$0.isDirectory && ($0.relativePath == Self.signatureFileName ||
                                ($0.relativePath as NSString).lastPathComponent == Self.signatureFileName)
        }) else {
            return .unsigned
        }

        guard let plistAny = try? PropertyListSerialization.propertyList(from: sigFile.data, options: [], format: nil),
              let plist = plistAny as? [String: Any] else {
            return SignatureVerificationResult(status: .invalid, reason: "Malformed _Signature.plist property list.")
        }

        let keyID = (plist["KeyID"] as? String) ?? (plist["keyId"] as? String) ?? (plist["keyID"] as? String)
        let signedAt = (plist["SignedAt"] as? Date) ?? (plist["signedAt"] as? Date)

        guard let signatureData = extractData(plist["Signature"] ?? plist["signature"]) else {
            return SignatureVerificationResult(
                status: .invalid,
                keyIdentifier: keyID,
                signedAt: signedAt,
                reason: "Missing Ed25519 signature bytes."
            )
        }

        let embeddedKeyData = extractData(plist["PublicKey"] ?? plist["publicKey"])
        let resolvedKeyData: Data?
        if let keyID, let registered = trustedPublicKeysByID[keyID] {
            if let embeddedKeyData, embeddedKeyData != registered {
                return SignatureVerificationResult(
                    status: .invalid,
                    keyIdentifier: keyID,
                    signedAt: signedAt,
                    reason: "Embedded public key does not match trusted key for '\(keyID)'."
                )
            }
            resolvedKeyData = registered
        } else if let embeddedKeyData {
            if !trustedRawPublicKeys.isEmpty && !trustedRawPublicKeys.contains(embeddedKeyData) {
                return SignatureVerificationResult(
                    status: .invalid,
                    keyIdentifier: keyID,
                    signedAt: signedAt,
                    reason: "Signing public key is not in trusted key set."
                )
            }
            resolvedKeyData = embeddedKeyData
        } else {
            resolvedKeyData = trustedRawPublicKeys.count == 1 ? trustedRawPublicKeys.first : nil
        }

        guard let keyData = resolvedKeyData else {
            return SignatureVerificationResult(
                status: .invalid,
                keyIdentifier: keyID,
                signedAt: signedAt,
                reason: "No public key available to verify signature."
            )
        }

        // If trusted keys were configured and embedded key isn't trusted
        if !trustedPublicKeysByID.isEmpty || !trustedRawPublicKeys.isEmpty {
            let matchesID = keyID.flatMap { trustedPublicKeysByID[$0] } == keyData
            let matchesSet = trustedRawPublicKeys.contains(keyData)
            if !matchesID && !matchesSet {
                return SignatureVerificationResult(
                    status: .invalid,
                    keyIdentifier: keyID,
                    signedAt: signedAt,
                    reason: "Public key is untrusted."
                )
            }
        }

        guard let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
            return SignatureVerificationResult(
                status: .invalid,
                keyIdentifier: keyID,
                signedAt: signedAt,
                reason: "Invalid Curve25519 public key bytes."
            )
        }

        // Verify optional per-file digest table if included
        if let fileDigests = (plist["Files"] as? [String: String]) ?? (plist["files"] as? [String: String]) {
            let nonSigFiles = Dictionary(
                uniqueKeysWithValues: files
                    .filter { !$0.isDirectory && ($0.relativePath as NSString).lastPathComponent != Self.signatureFileName }
                    .map { ($0.relativePath, $0.data) }
            )
            for (path, expectedHex) in fileDigests {
                guard let data = nonSigFiles[path] else {
                    return SignatureVerificationResult(
                        status: .invalid,
                        keyIdentifier: keyID,
                        signedAt: signedAt,
                        reason: "Signed file missing: \(path)"
                    )
                }
                let actualHex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                if actualHex.lowercased() != expectedHex.lowercased() {
                    return SignatureVerificationResult(
                        status: .invalid,
                        keyIdentifier: keyID,
                        signedAt: signedAt,
                        reason: "File hash mismatch for \(path)"
                    )
                }
            }
        }

        let payload = Self.canonicalPayload(for: files)
        if publicKey.isValidSignature(signatureData, for: payload) {
            return SignatureVerificationResult(
                status: .verified,
                keyIdentifier: keyID,
                signedAt: signedAt
            )
        }

        // Also support raw SHA256 digest signature if signed over digest bytes
        let digestData = Data(SHA256.hash(data: payload))
        if publicKey.isValidSignature(signatureData, for: digestData) {
            return SignatureVerificationResult(
                status: .verified,
                keyIdentifier: keyID,
                signedAt: signedAt
            )
        }

        return SignatureVerificationResult(
            status: .invalid,
            keyIdentifier: keyID,
            signedAt: signedAt,
            reason: "Ed25519 signature verification failed."
        )
    }

    private func extractData(_ raw: Any?) -> Data? {
        if let data = raw as? Data {
            return data
        }
        if let string = raw as? String {
            return Data(base64Encoded: string.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}
