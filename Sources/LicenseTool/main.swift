// Issues Fanfold Pro licences. The private key never enters the repository; pass its path.
//
//   swift run LicenseTool keygen <dir>
//   swift run LicenseTool issue --key <private-key-file> --name <name> --email <email>
//   swift run LicenseTool verify --public-key <base64> [<licence-file>]
#if APP_STORE
import Foundation

FileHandle.standardError.write(Data("LicenseTool is not part of App Store builds.\n".utf8))
exit(1)
#else
import CryptoKit
import Darwin
import Foundation
import LicenseCore

struct ToolError: Error, CustomStringConvertible {
    let description: String
}

let usage = """
    Usage:
      LicenseTool keygen <dir>
      LicenseTool issue --key <private-key-file> --name <name> --email <email>
      LicenseTool verify --public-key <base64> [<licence-file>]

    """

/// Creates `path` with `mode`; never replaces an existing file.
func writeNew(_ text: String, to path: String, mode: mode_t) throws {
    let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
    guard descriptor >= 0 else {
        throw ToolError(description: "\(path): \(String(cString: strerror(errno)))")
    }
    defer { close(descriptor) }
    let bytes = Array(text.utf8)
    guard write(descriptor, bytes, bytes.count) == bytes.count, fsync(descriptor) == 0 else {
        throw ToolError(description: "\(path): \(String(cString: strerror(errno)))")
    }
}

func keygen(directory: String) throws {
    if mkdir(directory, 0o700) != 0, errno != EEXIST {
        throw ToolError(description: "\(directory): \(String(cString: strerror(errno)))")
    }
    let key = Curve25519.Signing.PrivateKey()
    let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
    let privatePath = (directory as NSString).appendingPathComponent("license-signing.key")
    let publicPath = (directory as NSString).appendingPathComponent("license-signing.pub")
    try writeNew(key.rawRepresentation.base64EncodedString() + "\n", to: privatePath, mode: 0o600)
    try writeNew(publicKey + "\n", to: publicPath, mode: 0o644)
    FileHandle.standardError.write(Data("Private key: \(privatePath)\nPublic key:  \(publicPath)\n".utf8))
    print(publicKey)
}

func readPrivateKey(_ path: String) throws -> Curve25519.Signing.PrivateKey {
    var info = stat()
    guard stat(path, &info) == 0 else {
        throw ToolError(description: "\(path): \(String(cString: strerror(errno)))")
    }
    guard info.st_mode & 0o077 == 0 else {
        throw ToolError(description: "\(path) is readable by other users; run chmod 600 on it")
    }
    let text = try String(contentsOfFile: path, encoding: .utf8)
    guard let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
        let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    else { throw ToolError(description: "\(path) is not a LicenseTool private key") }
    return key
}

func issue(keyPath: String, name: String, email: String) throws {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { throw ToolError(description: "--name is empty") }
    guard email.contains("@") else { throw ToolError(description: "--email is not an address") }
    let key = try readPrivateKey(keyPath)
    let payload = LicensePayload(name: name, email: email, issued: Date(), id: UUID())
    let text = try LicenseCodec.encode(payload, signingKey: key)
    guard (try? LicenseCodec.decode(text, publicKey: key.publicKey)) == payload else {
        throw ToolError(description: "the issued licence did not verify")
    }
    print(text)
}

func verify(publicKey base64: String, licencePath: String?) throws {
    guard let raw = Data(base64Encoded: base64),
        let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
    else { throw ToolError(description: "--public-key is not a base64 Ed25519 public key") }
    let text: String
    if let licencePath {
        text = try String(contentsOfFile: licencePath, encoding: .utf8)
    } else {
        text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    }
    let payload: LicensePayload
    do {
        payload = try LicenseCodec.decode(text, publicKey: key)
    } catch LicenseFormatError.invalidSignature {
        throw ToolError(description: "signature does not match this public key")
    } catch {
        throw ToolError(description: "not a well-formed FANFOLD1 licence")
    }
    print("Valid: \(payload.name) <\(payload.email)>, issued \(payload.issued.ISO8601Format()), id \(payload.id)")
}

/// `--flag value` pairs; every flag in `required` must appear exactly once.
func options(_ arguments: ArraySlice<String>, required: Set<String>) throws -> [String: String] {
    var result: [String: String] = [:]
    var rest = arguments
    while let flag = rest.popFirst() {
        guard required.contains(flag), result[flag] == nil, let value = rest.popFirst() else {
            throw ToolError(description: usage)
        }
        result[flag] = value
    }
    guard Set(result.keys) == required else { throw ToolError(description: usage) }
    return result
}

let arguments = CommandLine.arguments.dropFirst()
do {
    switch arguments.first {
    case "keygen" where arguments.count == 2:
        try keygen(directory: arguments[arguments.startIndex + 1])
    case "issue":
        let values = try options(arguments.dropFirst(), required: ["--key", "--name", "--email"])
        try issue(keyPath: values["--key"]!, name: values["--name"]!, email: values["--email"]!)
    case "verify" where arguments.count == 3 || arguments.count == 4:
        let values = try options(arguments.dropFirst().prefix(2), required: ["--public-key"])
        try verify(publicKey: values["--public-key"]!, licencePath: arguments.count == 4 ? arguments.last : nil)
    default:
        throw ToolError(description: usage)
    }
} catch {
    FileHandle.standardError.write(Data("LicenseTool: \(error)\n".utf8))
    exit(1)
}
#endif
