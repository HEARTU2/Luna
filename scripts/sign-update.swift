// Signs a Luna disk image for the in-app updater, or creates the signing key.
//
//   swift scripts/sign-update.swift --new-key
//   swift scripts/sign-update.swift v1.1.0 dist/release/Luna-1.1.0.dmg
//
// The private key lives at ~/.luna-release/update-signing.key (0600 in a 0700 folder) and never
// enters the repository. The signature covers "luna-update-v1\n<tag>\n<sha256 of the image>", so an
// older signed image can't be offered under a newer tag. Writes <image>.sig as Base64.
import CryptoKit
import Foundation

let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".luna-release")
let keyFile = folder.appendingPathComponent("update-signing.key")
let arguments = Array(CommandLine.arguments.dropFirst())

func fail(_ text: String) -> Never { FileHandle.standardError.write(Data((text + "\n").utf8)); exit(1) }

if arguments == ["--new-key"] {
    guard !FileManager.default.fileExists(atPath: keyFile.path) else { fail("A key already exists at \(keyFile.path).") }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let key = Curve25519.Signing.PrivateKey()
    guard FileManager.default.createFile(atPath: keyFile.path, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                                         attributes: [.posixPermissions: 0o600]) else { fail("Couldn't write the key.") }
    print("Public key: \(key.publicKey.rawRepresentation.base64EncodedString())")
    exit(0)
}
guard arguments.count == 2, arguments[0].hasPrefix("v") else { fail("Usage: sign-update.swift <tag> <image.dmg> | --new-key") }
guard let text = try? String(contentsOf: keyFile, encoding: .utf8),
      let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("No usable key at \(keyFile.path).") }
let image = URL(fileURLWithPath: arguments[1])
let digest = SHA256.hash(data: try Data(contentsOf: image)).map { String(format: "%02x", $0) }.joined()
let message = Data("luna-update-v1\n\(arguments[0])\n\(digest)".utf8)
let signature = try key.signature(for: message)
try Data((signature.base64EncodedString() + "\n").utf8).write(to: URL(fileURLWithPath: image.path + ".sig"))
print("Signed \(image.lastPathComponent) for \(arguments[0]) with \(key.publicKey.rawRepresentation.base64EncodedString())")
