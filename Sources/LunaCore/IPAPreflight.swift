import CryptoKit
import Darwin
import Foundation
import MachO

public struct IPAPreflight: Sendable {
    public let bundleID: String
    public let version: String
    public let build: String
    public let bundleName: String
    public let displayName: String?
    public let executableName: String
    let executableSize: Int
    public let executableDigest: SHA256.Digest
    public let encrypted: Bool
    public let memberCount: Int
    public let executableCount: Int
    /// The App Store's version for this download (`bundleShortVersionString` in iTunesMetadata.plist).
    /// Apps may number their own build differently, so updates compare this with the catalog instead.
    public internal(set) var storeVersion: String? = nil
    /// The app's own `MinimumOSVersion` (iOS).
    public internal(set) var minimumOS: String? = nil

    public static func inspect(_ url: URL, expectedBundleID: String? = nil) throws -> Self {
        try inspect(url, expectedBundleID: expectedBundleID, scratchDirectory: FileManager.default.temporaryDirectory)
    }

    static func inspect(_ url: URL, expectedBundleID: String?, scratchDirectory: URL) throws -> Self {
        let archive = try IPAArchive(url)
        let files = Dictionary(uniqueKeysWithValues: archive.entries.filter { !$0.directory }.map { ($0.name, $0) })
        var root: String?
        var bundles: Set<String> = []
        let auxiliary = Set(["META-INF", "Symbols", "SwiftSupport", "WatchKitSupport2"])
        let storeFiles = Set(["iTunesArtwork", "iTunesArtwork@2x", "iTunesMetadata.plist"])
        for entry in archive.entries {
            let parts = entry.name.split(separator: "/")
            guard let top = parts.first else { throw IPAError.layout }
            if top != "Payload" {
                guard auxiliary.contains(String(top)) || (parts.count == 1 && !entry.directory && storeFiles.contains(entry.name))
                else { throw IPAError.layout }
                continue
            }
            if parts.count == 1, entry.directory { continue }
            guard parts.count >= 2, parts[1].hasSuffix(".app"), !parts[1].hasPrefix("."),
                  parts.count > 2 || entry.directory else { throw IPAError.layout }
            let appRoot = "Payload/" + parts[1]
            guard root == nil || root == appRoot else { throw IPAError.layout }
            root = appRoot
            bundles.insert(appRoot)
            var path = appRoot
            for part in parts.dropFirst(2) {
                path += "/" + part
                if bundleKinds[URL(fileURLWithPath: String(part)).pathExtension.lowercased()] != nil {
                    bundles.insert(path)
                }
            }
        }
        guard let root, let mainPlist = files[root + "/Info.plist"] else { throw IPAError.layout }
        let main = try readPlist(mainPlist, from: archive)
        guard main["CFBundlePackageType"] as? String == "APPL",
              main["CFBundleSupportedPlatforms"] as? [String] == ["iPhoneOS"],
              let id = main["CFBundleIdentifier"] as? String, isBundleIdentifier(id),
              let version = main["CFBundleShortVersionString"] as? String, isVersion(version),
              let build = main["CFBundleVersion"] as? String, isVersion(build) else { throw IPAError.layout }
        if let expectedBundleID, id != expectedBundleID { throw IPAError.wrongApp }
        guard let seal = files[root + "/_CodeSignature/CodeResources"], seal.size > 0 else { throw IPAError.signature }

        var declarations: [String: Set<Int32>] = [:]
        var checkedPlists = Set([mainPlist.name])
        var mainExecutable: String?
        var watchRoots: [String] = []
        for bundle in bundles.sorted() {
            try Task.checkCancellation()
            let kind = URL(fileURLWithPath: bundle).pathExtension.lowercased()
            guard let types = bundleKinds[kind] else { throw IPAError.layout }
            let plistPath = bundle + "/Info.plist"
            guard let entry = files[plistPath] else {
                if kind == "bundle" { continue }
                throw IPAError.layout
            }
            let fields = bundle == root ? main : try readPlist(entry, from: archive)
            checkedPlists.insert(plistPath)
            if kind == "bundle", fields["CFBundleExecutable"] == nil { continue }
            guard let name = fields["CFBundleExecutable"] as? String, isExecutableName(name),
                  files[bundle + "/" + name] != nil else { throw IPAError.executable }
            declarations[bundle + "/" + name] = types
            if bundle == root { mainExecutable = name }
            if bundle.hasPrefix(root + "/Watch/"),
               bundle.dropFirst(root.count + "/Watch/".count).split(separator: "/").count == 1,
               kind == "app", fields["CFBundleSupportedPlatforms"] as? [String] == ["WatchOS"] {
                watchRoots.append(bundle)
            }
        }
        guard let mainExecutable, let mainEntry = files[root + "/" + mainExecutable] else { throw IPAError.executable }
        var mainDigest: SHA256.Digest?
        var encrypted = false
        var count = 0
        for entry in archive.entries where !checkedPlists.contains(entry.name) {
            let types = declarations[entry.name]
            let required = types != nil || entry.name.lowercased().hasSuffix(".dylib") ||
                entry.name.lowercased().hasSuffix(".so")
            // Unix mode bits are common on data files. Declared code and Mach-O magic are checked independently.
            let isMain = entry.name == mainEntry.name
            guard let (slices, digest) = try inspectCode(entry, from: archive, required: required, hash: isMain,
                                                         scratchDirectory: scratchDirectory) else { continue }
            let onWatch = watchRoots.contains { entry.name.hasPrefix($0 + "/") }
            let insideApp = entry.name.hasPrefix(root + "/")
            let requiredPlatform = onWatch ? PLATFORM_WATCHOS : PLATFORM_IOS
            let allowedCPU: Set<String> = onWatch ? ["arm64", "arm64e", "arm64_32", "arm"] : ["arm64", "arm64e", "arm"]
            let allowedTypes = types ?? [MH_EXECUTE, MH_DYLIB, MH_BUNDLE]
            guard slices.allSatisfy({
                allowedTypes.contains($0.fileType) && allowedCPU.contains($0.architecture) &&
                    $0.platforms.count == 1 && $0.platforms[0].id == requiredPlatform
            }) else { throw IPAError.executable }
            guard !insideApp || slices.allSatisfy(\.hasSignature) else { throw IPAError.signature }
            if isMain {
                guard slices.contains(where: { ["arm64", "arm64e"].contains($0.architecture) }) else {
                    throw IPAError.executable
                }
                mainDigest = digest
            }
            encrypted = encrypted || (insideApp && slices.contains { $0.encryption == .declaredEncrypted })
            count += 1
        }
        guard let mainDigest else { throw IPAError.executable }
        let storeVersion = files["iTunesMetadata.plist"].flatMap { try? readPlist($0, from: archive) }
            .flatMap { $0["bundleShortVersionString"] as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { !$0.isEmpty && $0.utf8.count <= 64 ? $0 : nil }
        var report = Self(bundleID: id, version: version, build: build,
                    bundleName: String(root.dropFirst("Payload/".count)),
                    displayName: (main["CFBundleDisplayName"] as? String) ?? (main["CFBundleName"] as? String),
                    executableName: mainExecutable, executableSize: mainEntry.size,
                    executableDigest: mainDigest, encrypted: encrypted,
                    memberCount: archive.entries.count, executableCount: count, storeVersion: storeVersion)
        report.minimumOS = (main["MinimumOSVersion"] as? String).flatMap { $0.utf8.count <= 16 ? $0 : nil }
        return report
    }

    private static let bundleKinds: [String: Set<Int32>] = [
        "app": [MH_EXECUTE], "appex": [MH_EXECUTE], "framework": [MH_DYLIB], "xpc": [MH_EXECUTE],
        "bundle": [MH_BUNDLE, MH_DYLIB], "plugin": [MH_BUNDLE, MH_DYLIB],
    ]

    private static func readPlist(_ entry: IPAArchive.Entry, from archive: IPAArchive) throws -> [String: Any] {
        guard (1...1_048_576).contains(entry.size) else { throw IPAError.limit }
        var bytes = Data()
        try archive.stream(entry) { bytes.append(contentsOf: $0) }
        guard let result = try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil),
              let fields = result as? [String: Any] else { throw IPAError.layout }
        return fields
    }

    private static func inspectCode(_ entry: IPAArchive.Entry, from archive: IPAArchive, required: Bool, hash: Bool,
                                    scratchDirectory: URL) throws -> ([MachOSliceInfo], SHA256.Digest?)? {
        var prefix = Data()
        var scratch: FileHandle?
        var digest = hash ? SHA256() : nil
        defer { try? scratch?.close() }

        try archive.stream(entry) { chunk in
            digest?.update(bufferPointer: UnsafeRawBufferPointer(chunk))
            var prefixLength = 0
            if scratch == nil && !required {
                guard prefix.count < 4 else { return }
                prefixLength = min(4 - prefix.count, chunk.count)
                prefix.append(contentsOf: chunk.prefix(prefixLength))
                guard MachOInspector.hasMagic(prefix) else { return }
            }
            do {
                let file: FileHandle
                if let scratch {
                    file = scratch
                } else {
                    file = try openInspectionFile(in: scratchDirectory)
                    scratch = file
                    if !prefix.isEmpty { try file.write(contentsOf: prefix) }
                }
                try file.write(contentsOf: Data(chunk.dropFirst(prefixLength)))
            } catch {
                throw IPAError.inspectionStorage
            }
        }
        guard let scratch else {
            if required { throw IPAError.executable }
            return nil
        }
        do {
            let slices = try MachOInspector.inspect(scratch, length: UInt64(entry.size))
            return (slices, digest?.finalize())
        } catch {
            throw IPAError.executable
        }
    }

    private static func openInspectionFile(in directory: URL) throws -> FileHandle {
        let path = directory.appendingPathComponent("luna-code-\(UUID())").path
        let descriptor = open(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw IPAError.inspectionStorage }
        // Mach-O metadata needs random access even for compressed ZIP entries. Keep the file unnamed.
        guard unlink(path) == 0 else {
            close(descriptor)
            throw IPAError.inspectionStorage
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private static func isVersion(_ value: String) -> Bool {
        value.utf8.count <= 64 && value.range(of: #"^[0-9]{1,18}(\.[0-9]{1,18}){0,7}\z"#,
                                              options: .regularExpression) != nil
    }

    private static func isExecutableName(_ value: String) -> Bool {
        !value.hasPrefix(".") && !value.hasSuffix(".") && !value.hasSuffix(" ") &&
            value.range(of: #"^[A-Za-z0-9_+ .-]{1,255}\z"#, options: .regularExpression) != nil
    }
}
