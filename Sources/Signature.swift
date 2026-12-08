import CryptoKit
import Foundation

/// Updates are signed by the author, so a changed file is never installed.
enum Signature {
    static func valid(_ message: Data, _ signature: Data, by publicKey: String) -> Bool {
        guard let raw = Data(base64Encoded: publicKey), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return false }
        return key.isValidSignature(signature, for: message)
    }
}
