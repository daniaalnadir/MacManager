import CryptoKit
import Foundation

// Fail publication if the release secret doesn't match the key shipped in the app.
let args = CommandLine.arguments
guard args.count == 4,
  let rawKey = Data(base64Encoded: args[1]),
  let signature = Data(base64Encoded: args[2])
else { exit(1) }
let key = try Curve25519.Signing.PublicKey(rawRepresentation: rawKey)
let archive = try Data(contentsOf: URL(fileURLWithPath: args[3]), options: .mappedIfSafe)
guard key.isValidSignature(signature, for: archive) else {
  FileHandle.standardError.write(Data("Update signature does not match the app's public key.\n".utf8))
  exit(1)
}
