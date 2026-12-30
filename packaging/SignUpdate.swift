import CryptoKit
import Foundation
import Security

// Release utility only. No private key or signing logic is included in Notcha.
// Persist the key as non-exportable. Never replace a missing or inaccessible
// release key during a build, and never sign on a user's Mac during an update.
@main struct SignUpdate {
    private static let tag = Data("com.local.notchisland.distribution.p256.v1".utf8)

    static func fail(_ reason: String) -> Never {
        FileHandle.standardError.write(Data((reason + "\n").utf8))
        exit(1)
    }

    private static func key(create: Bool) -> SecKey {
        let query: [CFString: Any] = [
            kSecClass: kSecClassKey, kSecAttrApplicationTag: tag,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate, kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecReturnRef: true, kSecMatchLimit: kSecMatchLimitOne
        ]
        var reference: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &reference)
        if status == errSecSuccess, let reference { return reference as! SecKey }
        guard create && status == errSecItemNotFound else {
            fail("No accessible Notcha update signing key on this Mac (\(status)).")
        }
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256,
            kSecPrivateKeyAttrs: [
                kSecAttrLabel: "Notcha Release Signing", kSecAttrApplicationTag: tag,
                kSecAttrIsPermanent: true, kSecAttrIsExtractable: false,
                kSecAttrCanSign: true, kSecAttrIsSensitive: true
            ] as [CFString: Any]
        ]
        var error: Unmanaged<CFError>?
        guard let newKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            fail("Keychain could not create the update key.")
        }
        return newKey
    }

    private static func publicKey(_ signer: SecKey) -> String {
        guard let publicPart = SecKeyCopyPublicKey(signer),
              let bytes = SecKeyCopyExternalRepresentation(publicPart, nil) as Data? else {
            fail("Could not read the public update key.")
        }
        return bytes.base64EncodedString()
    }

    static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--create"] || args == ["--public-key"] {
            print(publicKey(key(create: args == ["--create"])))
            return
        }
        if args == ["--self-test"] {
            let signer = key(create: false)
            guard publicKey(signer) == UpdateTrust.publicKey else { fail("Unexpected signer.") }
            let test = Data("Notcha local signing check".utf8)
            let publicBytes = Data(base64Encoded: UpdateTrust.publicKey)!
            let verifier = try P256.Signing.PublicKey(x963Representation: publicBytes)
            guard let bytes = SecKeyCreateSignature(signer, .ecdsaSignatureMessageX962SHA256, test as CFData, nil) as Data?,
                  verifier.isValidSignature(try P256.Signing.ECDSASignature(derRepresentation: bytes), for: test) else {
                fail("Keychain signing check failed.")
            }
            print("PASS dedicated Keychain signing identity and embedded public key")
            return
        }
        guard args.count == 3, ["--sign", "--verify"].contains(args[0]),
              args[1].range(of: #"^[0-9]{1,8}(\.[0-9]{1,8}){2}$"#, options: .regularExpression) != nil else {
            fail("Usage: SignUpdate --sign|--verify VERSION RELEASE_DIRECTORY")
        }
        let location = URL(fileURLWithPath: args[2], isDirectory: true).resolvingSymlinksInPath()
        let archive = location.appendingPathComponent(UpdateTrust.archive)
        let signature = location.appendingPathComponent(UpdateTrust.signature)
        let digest = UpdateTrust.digest(try Data(contentsOf: archive))
        if args[0] == "--sign" {
            guard !location.pathComponents.contains("personal") else { fail("Personal builds are private.") }
            let signer = key(create: false)
            guard publicKey(signer) == UpdateTrust.publicKey else { fail("The release key does not match Notcha.") }
            let message = UpdateTrust.message(version: args[1], digest: digest)
            guard let bytes = SecKeyCreateSignature(signer, .ecdsaSignatureMessageX962SHA256, message as CFData, nil) as Data?,
                  UpdateTrust.verify(signature: bytes, version: args[1], digest: digest) else { fail("Signing failed.") }
            try bytes.write(to: signature, options: .atomic)
        }
        let signed = try Data(contentsOf: signature)
        guard UpdateTrust.verify(signature: signed, version: args[1], digest: digest) else {
            fail("Invalid Notcha release signature.")
        }
        print("Verified signed Notcha \(args[1]) archive.")
    }
}
