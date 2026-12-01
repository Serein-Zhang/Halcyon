import CryptoKit
import Foundation

let arguments = CommandLine.arguments

guard arguments.count == 3 else {
    fputs("usage: generate-smoke-key <private-key-file> <public-key-file>\n", stderr)
    exit(EXIT_FAILURE)
}

let privateURL = URL(fileURLWithPath: arguments[1])
let publicURL = URL(fileURLWithPath: arguments[2])
let key = Curve25519.Signing.PrivateKey()
let privateBase64 = Data(key.rawRepresentation).base64EncodedString()
let publicBase64 = Data(key.publicKey.rawRepresentation).base64EncodedString()

try Data(privateBase64.utf8).write(to: privateURL, options: .atomic)
try Data(publicBase64.utf8).write(to: publicURL, options: .atomic)
try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: privateURL.path)
