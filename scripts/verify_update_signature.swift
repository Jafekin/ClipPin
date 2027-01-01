// Checks an update the way installed copies of ClipPin do.
// Usage: swift verify_update_signature.swift <SUPublicEDKey> <signature> <file>
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4,
      let keyData = Data(base64Encoded: arguments[1]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
      let signature = Data(base64Encoded: arguments[2]),
      let file = try? Data(contentsOf: URL(fileURLWithPath: arguments[3]), options: .mappedIfSafe) else {
    print("error: Expected a public key, a signature and a file")
    exit(2)
}
guard key.isValidSignature(signature, for: file) else {
    print("error: The update is not signed with the key that matches SUPublicEDKey. Installed copies would reject it.")
    exit(1)
}
