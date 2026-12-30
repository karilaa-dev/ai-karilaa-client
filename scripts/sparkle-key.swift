// Sparkle generate_keys -x exports a base64-encoded 32-byte Ed25519 seed.
// Derive the public key from the exact signing key, including on test builds.
import CryptoKit
import Foundation

guard let line = readLine(), let seed = Data(base64Encoded: line), seed.count == 32,
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
    FileHandle.standardError.write(Data("Expected a Sparkle Ed25519 seed.\n".utf8))
    exit(1)
}
print(key.publicKey.rawRepresentation.base64EncodedString())
