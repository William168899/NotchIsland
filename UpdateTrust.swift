import Foundation
import CryptoKit

// The distribution key is independent of GitHub, Developer ID and the code
// signing identity used for local builds. The private key stays on the release Mac.
enum UpdateTrust {
    static let publicKey = "BA0tf722fHE6L8EKhZKM2Zf9dtgMvd81dJmN3lsY2DQqPR+AsnEg52gUCmGlTqHMjMC+ONnkoMoTLCV3ziGZFuk="
    static let archive = "Notcha-Setup.zip"
    static let signature = archive + ".sig"

    static func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    // Sign the *exact* version, file name and digest. A release tag cannot
    // be repointed at a different build or an archive from an older version.
    static func message(version: String, digest: String) -> Data {
        Data("Notcha update 1\n\(version)\n\(archive)\n\(digest)\n".utf8)
    }

    static func verify(signature: Data, version: String, digest: String,
                       key: String = publicKey) -> Bool {
        guard let bytes = Data(base64Encoded: key),
              let signer = try? P256.Signing.PublicKey(x963Representation: bytes),
              let signed = try? P256.Signing.ECDSASignature(derRepresentation: signature) else { return false }
        return signer.isValidSignature(signed, for: message(version: version, digest: digest))
    }
}
