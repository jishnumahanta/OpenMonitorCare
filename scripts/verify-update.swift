// Checks an update archive's EdDSA signature against the public key inside the app, the way installed copies will:
//
//   swift scripts/verify-update.swift build/OpenMonitorCare.zip <signature> build/OpenMonitorCare.app
//
// The release workflow runs this before publishing, so a signing secret that doesn't match the app's SUPublicEDKey
// stops the release instead of reaching users, whose apps would refuse the update.
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 4 else {
    FileHandle.standardError.write(Data("usage: verify-update.swift <archive> <signature> <app>\n".utf8))
    exit(2)
}
let info = URL(fileURLWithPath: args[3]).appendingPathComponent("Contents/Info.plist")
guard let plist = NSDictionary(contentsOf: info),
      let publicKeyBase64 = plist["SUPublicEDKey"] as? String,
      let publicKeyData = Data(base64Encoded: publicKeyBase64),
      let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData) else {
    print("No valid SUPublicEDKey in \(info.path)")
    exit(1)
}
guard let signature = Data(base64Encoded: args[2]) else {
    print("The signature isn't base64")
    exit(1)
}
let archive = try Data(contentsOf: URL(fileURLWithPath: args[1]))
if publicKey.isValidSignature(signature, for: archive) {
    print("Signature matches the app's public key (\(archive.count) bytes)")
} else {
    print("Signature does NOT match the app's public key: installed copies would reject this update")
    exit(1)
}
