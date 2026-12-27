// Read one locally generated PEM sequence from a pipe. Only codesign needs
// access to the signing key. Nothing is added to system or user trust settings.
import Foundation
import Security

func check(_ status: OSStatus) {
    guard status == errSecSuccess else {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

let pem = FileHandle.standardInput.readDataToEndOfFile() as CFData
var format = SecExternalFormat.formatPEMSequence
var kind = SecExternalItemType.itemTypeAggregate
// Validate the input before making changes. Passing nil as the destination
// leaves the Keychain untouched.
check(SecItemImport(pem, nil, &format, &kind, [], nil, nil, nil))
if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "--validate" { exit(0) }
guard CommandLine.arguments.count == 2 else { exit(2) }
var login: SecKeychain?
check(SecKeychainOpen(CommandLine.arguments[1], &login))
guard let login else { exit(1) }
var signer: SecTrustedApplication?
check(SecTrustedApplicationCreateFromPath("/usr/bin/codesign", &signer))
guard let signer else { exit(1) }
var acl: SecAccess?
check(SecAccessCreate("NotchIsland Local Development" as CFString, [signer] as CFArray, &acl))
guard let acl else { exit(1) }
let usage = [kSecAttrCanSign] as CFArray
let attributes = [kSecAttrIsPermanent, kSecAttrIsSensitive] as CFArray
var params = SecItemImportExportKeyParameters()
params.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
params.flags = .importOnlyOne
params.accessRef = Unmanaged.passUnretained(acl)
params.keyUsage = Unmanaged.passUnretained(usage)
params.keyAttributes = Unmanaged.passUnretained(attributes)
withExtendedLifetime((acl, usage, attributes)) {
    check(SecItemImport(pem, nil, &format, &kind, [], &params, login, nil))
}

