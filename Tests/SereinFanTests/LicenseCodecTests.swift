import CryptoKit
import Foundation
import LicenseCore
import Testing

private let payload = LicensePayload(
    name: "Serein Zhang", email: "owner@example.com",
    issued: Date(timeIntervalSince1970: 1_795_000_000.75),
    id: UUID(uuidString: "6F1C2A52-8D7E-4C1B-9B0A-3E5F7A9C1D24")!)

private func parts(_ text: String) -> (body: String, signature: String) {
    let halves = text.dropFirst(LicenseCodec.prefix.count).split(separator: ".")
    return (String(halves[0]), String(halves[1]))
}

@Test func licenceRoundTripIgnoresWhitespace() throws {
    let key = Curve25519.Signing.PrivateKey()
    let text = try LicenseCodec.encode(payload, signingKey: key)
    #expect(text.hasPrefix("FANFOLD1-"))
    #expect(payload.issued.timeIntervalSince1970 == 1_795_000_000)
    #expect(try LicenseCodec.decode(text, publicKey: key.publicKey) == payload)

    // Mail clients wrap long lines; pasted text may also carry indentation.
    var wrapped = "  "
    for (offset, character) in text.enumerated() {
        if offset > 0, offset % 24 == 0 { wrapped += "\r\n\t " }
        wrapped.append(character)
    }
    #expect(try LicenseCodec.decode(wrapped + "\n", publicKey: key.publicKey) == payload)
}

@Test func alteredLicenceFailsVerification() throws {
    let key = Curve25519.Signing.PrivateKey()
    let text = try LicenseCodec.encode(payload, signingKey: key)
    let (body, signature) = parts(text)

    // Same signature over a payload naming someone else.
    let forged = try LicenseCodec.encode(
        LicensePayload(name: "Mallory", email: payload.email, issued: payload.issued, id: payload.id),
        signingKey: key)
    let forgedText = LicenseCodec.prefix + parts(forged).body + "." + signature
    #expect(throws: LicenseFormatError.invalidSignature) {
        try LicenseCodec.decode(forgedText, publicKey: key.publicKey)
    }

    // A different signature over the original payload.
    let otherSignature = LicenseCodec.base64URL(try key.signature(for: Data("other".utf8)))
    #expect(throws: LicenseFormatError.invalidSignature) {
        try LicenseCodec.decode(LicenseCodec.prefix + body + "." + otherSignature, publicKey: key.publicKey)
    }
}

@Test func licenceFromAnotherKeyIsRejected() throws {
    let text = try LicenseCodec.encode(payload, signingKey: Curve25519.Signing.PrivateKey())
    #expect(throws: LicenseFormatError.invalidSignature) {
        try LicenseCodec.decode(text, publicKey: Curve25519.Signing.PrivateKey().publicKey)
    }
}

@Test func malformedLicencesAreRejected() throws {
    let key = Curve25519.Signing.PrivateKey()
    let text = try LicenseCodec.encode(payload, signingKey: key)
    let (body, signature) = parts(text)
    let signedNonsense = LicenseCodec.prefix + LicenseCodec.base64URL(Data("nonsense".utf8)) + "."
        + LicenseCodec.base64URL(try key.signature(for: Data("nonsense".utf8)))
    let candidates = [
        "",
        "FANFOLD1-",
        "FANFOLD2-" + body + "." + signature,
        LicenseCodec.prefix + body + signature,
        LicenseCodec.prefix + body + "." + signature + ".",
        LicenseCodec.prefix + body + ".",
        LicenseCodec.prefix + "." + signature,
        LicenseCodec.prefix + body + "=." + signature,
        LicenseCodec.prefix + body.replacingOccurrences(of: "-", with: "+") + "+/." + signature,
        signedNonsense,
    ]
    for candidate in candidates {
        #expect(throws: LicenseFormatError.malformed, "\(candidate)") {
            try LicenseCodec.decode(candidate, publicKey: key.publicKey)
        }
    }
}
