import Foundation
import CryptoKit
import Security

// Decode PKCS#8 directly. Fixed offsets in OpenSSL output can lose leading zeros.
func prepare() throws {
    let source = URL(fileURLWithPath: CommandLine.arguments[1])
    let destination = URL(fileURLWithPath: CommandLine.arguments[2])
    let chain = try Data(contentsOf: source.appendingPathComponent("certificate.p7b"))
    let leaf = FileHandle.standardInput.readDataToEndOfFile()
    let der = try Data(contentsOf: source.appendingPathComponent("identity.pk8"))
    let key = try P256.Signing.PrivateKey(derRepresentation: der)
    guard chain.count <= 65536, chain.range(of: leaf) != nil,
          let certificate = SecCertificateCreateWithData(nil, leaf as CFData),
          let publicKey = SecCertificateCopyKey(certificate),
          let bytes = SecKeyCopyExternalRepresentation(publicKey, nil),
          bytes as Data == key.publicKey.x963Representation else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let files = ["certificate.p7b": chain, "leaf.cer": leaf, "private.x963": key.x963Representation]
    if CommandLine.arguments[3] == "--export" {
        let data = try PropertyListSerialization.data(fromPropertyList: files, format: .binary, options: 0)
        try data.write(to: destination, options: .withoutOverwriting)
        print("已生成 offline-mfi/FuPlay-Identity.plist。文件含私钥，仅供本人导入，请勿分享。")
    } else {
        for (name, data) in files {
            try data.write(to: destination.appendingPathComponent(name))
        }
    }
}

do {
    try prepare()
} catch {
    fputs("无法准备配件凭据，请检查证书、私钥是否匹配，以及目标文件是否已存在。\n", stderr)
    exit(1)
}
