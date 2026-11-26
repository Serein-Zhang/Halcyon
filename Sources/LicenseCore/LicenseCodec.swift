// The App Store edition has no licensing; `-DAPP_STORE` builds compile this module empty.
#if !APP_STORE
import CryptoKit
import Foundation

/// Who a Fanfold Pro licence was issued to.
package struct LicensePayload: Codable, Equatable, Sendable {
    package let name: String
    package let email: String
    /// Whole seconds; the JSON carries ISO 8601 without fractions.
    package let issued: Date
    package let id: UUID

    package init(name: String, email: String, issued: Date, id: UUID) {
        self.name = name
        self.email = email
        self.issued = Date(timeIntervalSince1970: issued.timeIntervalSince1970.rounded(.down))
        self.id = id
    }
}

package enum LicenseFormatError: Error, Equatable, Sendable {
    /// Not a `FANFOLD1-` licence, or a part does not decode.
    case malformed
    /// Well formed, but the signature does not match the payload under the given public key.
    case invalidSignature
}

/// Offline licence text: `FANFOLD1-<payload>.<signature>`, both parts unpadded base64url.
/// The payload is JSON; the Ed25519 signature covers exactly the payload bytes carried in the
/// text, so verification never depends on how the JSON was formatted.
package enum LicenseCodec {
    package static let prefix = "FANFOLD1-"

    package static func encode(
        _ payload: LicensePayload, signingKey: Curve25519.Signing.PrivateKey
    ) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let body = try encoder.encode(payload)
        let signature = try signingKey.signature(for: body)
        return prefix + base64URL(body) + "." + base64URL(signature)
    }

    /// Verifies before decoding. Whitespace anywhere (line breaks added by mail clients) is ignored.
    package static func decode(
        _ text: String, publicKey: Curve25519.Signing.PublicKey
    ) throws(LicenseFormatError) -> LicensePayload {
        let compact = String(
            String.UnicodeScalarView(
                text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }))
        guard compact.hasPrefix(prefix) else { throw .malformed }
        let parts = compact.dropFirst(prefix.count)
            .split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2,
            let body = data(base64URL: parts[0]),
            let signature = data(base64URL: parts[1])
        else { throw .malformed }
        guard publicKey.isValidSignature(signature, for: body) else { throw .invalidSignature }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(LicensePayload.self, from: body) else {
            throw .malformed
        }
        return payload
    }

    package static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    package static func data(base64URL text: Substring) -> Data? {
        guard !text.isEmpty,
            text.unicodeScalars.allSatisfy({
                ("A"..."Z").contains($0) || ("a"..."z").contains($0) || ("0"..."9").contains($0)
                    || $0 == "-" || $0 == "_"
            })
        else { return nil }
        let base64 = text.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
    }
}
#endif
