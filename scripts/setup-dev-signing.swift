#!/usr/bin/swift -suppress-warnings
// Run once on a developer Mac. Never called by a build or a release job.
import Foundation
import Security
import CryptoKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
func check(_ status: OSStatus) {
    if status != errSecSuccess { fail("无法配置开发签名。钥匙串错误 \(status)。") }
}

umask(0o077)
let home = FileManager.default.homeDirectoryForCurrentUser
let directory = home.appendingPathComponent("Library/Developer/PimTap/DevSigning")
let pin = directory.appendingPathComponent("identity.sha1")
let login = home.appendingPathComponent("Library/Keychains/login.keychain-db")
let label = "PimTap Dev Local Signing"
let manager = FileManager.default
try manager.createDirectory(at: directory, withIntermediateDirectories: true)
guard directory.resolvingSymlinksInPath().path == directory.standardizedFileURL.path else { fail("请检查开发签名目录。") }
let lock = open(directory.appendingPathComponent("setup.lock").path, O_CREAT | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { fail("开发签名正在配置，请检查 DevSigning/setup.lock。") }
// The advisory lock is released on process exit, including failures.

var keychain: SecKeychain?
check(SecKeychainOpen(login.path, &keychain))
guard let keychain else { fail("请先打开登录钥匙串。") }
let query: [CFString: Any] = [kSecClass: kSecClassCertificate, kSecMatchSearchList: [keychain],
                             kSecMatchSubjectContains: label, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true]
func certificates() -> [SecCertificate] {
    var results: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &results)
    if status == errSecItemNotFound { return [] }
    check(status)
    return (results as? [SecCertificate] ?? []).filter { SecCertificateCopySubjectSummary($0) as String? == label }
}
// codesign identifies its signing certificate by the SHA-1 fingerprint of the DER.
func fingerprint(_ cert: SecCertificate) -> String {
    Insecure.SHA1.hash(data: SecCertificateCopyData(cert) as Data).map { String(format: "%02x", $0) }.joined()
}
let existing = certificates()
if manager.fileExists(atPath: pin.path) {
    let saved = try String(contentsOf: pin, encoding: .utf8).trimmingCharacters(in: .newlines)
    guard existing.map(fingerprint).contains(saved) else { fail("已固定的证书不可用。请检查登录钥匙串，未更换签名。") }
    print("开发签名已配置，沿用现有证书。")
    exit(0)
}
guard existing.isEmpty else { fail("发现同名开发证书。请先核对原证书与指纹，未生成新身份。") }

// Keep the PEM sequence in a pipe. No private key file, shell argument or log.
let generator = Process(), pipe = Pipe()
generator.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
generator.arguments = ["req", "-new", "-x509", "-newkey", "rsa:3072", "-sha256", "-nodes", "-days", "3650",
                       "-subj", "/CN=" + label, "-addext", "basicConstraints=critical,CA:FALSE",
                       "-addext", "keyUsage=critical,digitalSignature", "-addext", "extendedKeyUsage=critical,codeSigning",
                       "-keyout", "/dev/stdout", "-out", "/dev/stdout"]
generator.standardOutput = pipe
generator.standardInput = FileHandle.nullDevice
generator.standardError = FileHandle.nullDevice
generator.environment = [:]
try generator.run()
var pem = pipe.fileHandleForReading.readDataToEndOfFile()
generator.waitUntilExit()
guard generator.terminationStatus == 0, pem.range(of: Data("BEGIN CERTIFICATE".utf8)) != nil else { fail("生成本机开发证书失败。") }
var trusted: SecTrustedApplication?, access: SecAccess?
check(SecTrustedApplicationCreateFromPath("/usr/bin/codesign", &trusted))
check(SecAccessCreate(label as CFString, [trusted!] as CFArray, &access))
let purposes = [kSecAttrCanSign] as CFArray
let attributes = [kSecAttrIsPermanent, kSecAttrIsSensitive] as CFArray
var parameters = SecItemImportExportKeyParameters()
parameters.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
parameters.accessRef = .passUnretained(access!)
parameters.keyUsage = .passUnretained(purposes)
parameters.keyAttributes = .passUnretained(attributes) // Omit kSecAttrIsExtractable.
var format = SecExternalFormat.formatPEMSequence
var type = SecExternalItemType.itemTypeAggregate
let result = withExtendedLifetime((access, purposes, attributes)) {
    SecItemImport(pem as CFData, nil, &format, &type, [], &parameters, keychain, nil)
}
pem.resetBytes(in: 0..<pem.count)
check(result)
let imported = certificates()
guard imported.count == 1 else { fail("请在登录钥匙串中核对开发证书。") }
let leaf = fingerprint(imported[0])
try Data((leaf + "\n").utf8).write(to: pin, options: .withoutOverwriting)
print("已将本机开发签名存入登录钥匙串，证书指纹为 \(leaf)。")
