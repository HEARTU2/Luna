import CryptoKit
import Darwin
import Foundation

public struct InstalledApp: Equatable, Identifiable, Sendable {
    public enum Layout: String, Sendable {
        case wrapped, contents, flat
    }

    public var id: URL { bundleURL }
    public let bundleURL: URL
    public let bundleID: String
    public let name: String
    public let version: String?
    public let build: String?
    public let layout: Layout
    /// When the bundle folder was created on this Mac.
    public let added: Date
    /// Whether it was protected when this entry was read.
    public let isProtected: Bool
    fileprivate let root: URL
    fileprivate let identity: FileIdentity
    /// The App Store's version of this copy, when Luna recorded it at install.
    public internal(set) var storeVersion: String? = nil
    /// When Luna installed this exact copy from the App Store, if it did.
    public internal(set) var storeInstallDate: Date? = nil

    public var canMoveToTrash: Bool { !isProtected }
    /// Luna can replace any unprotected app it can see, whatever layout the previous copy used.
    public var canUpdateFromPackage: Bool { !isProtected }
}

/// Apps the person using Luna has chosen never to have replaced or removed.
public struct ProtectedApps: Equatable, Sendable {
    /// Lowercased bundle identifiers in a stable order.
    public let identifiers: [String]

    public init(_ identifiers: [String] = []) {
        self.identifiers = Set(identifiers.map { $0.lowercased() }).sorted()
    }

    public func contains(_ bundleIdentifier: String) -> Bool {
        identifiers.contains(bundleIdentifier.lowercased())
    }

    public func setting(_ bundleIdentifier: String, protected: Bool) -> Self {
        let others = identifiers.filter { $0 != bundleIdentifier.lowercased() }
        return Self(protected ? others + [bundleIdentifier] : others)
    }
}

fileprivate struct FileIdentity: Hashable, Sendable {
    let device: Int32
    let inode: UInt64

    init(_ information: stat) {
        device = information.st_dev
        inode = information.st_ino
    }
}

public struct InstalledInventory: Sendable {
    public let apps: [InstalledApp]
    public let inaccessibleFolders: [URL]
}

public struct InstalledAppScanner: Sendable {
    private let roots: [URL]
    /// Read at each scan, so a changed choice applies at once.
    private let protection: @Sendable () -> ProtectedApps
    /// Bundle paths Luna installed. A converted app is a macOS bundle and would otherwise be skipped.
    private let registered: @Sendable () -> [InstallRegistry.Record]

    public init(protection: @escaping @Sendable () -> ProtectedApps = { ProtectedApps() }) {
        self.init(roots: [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        ], protection: protection)
    }

    public init(protection: @escaping @Sendable () -> ProtectedApps = { ProtectedApps() },
                registered: @escaping @Sendable () -> [InstallRegistry.Record] = { [] }) {
        self.init(roots: [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        ], protection: protection, registered: registered)
    }

    public init(roots: [URL], protection: @escaping @Sendable () -> ProtectedApps = { ProtectedApps() },
                registered: @escaping @Sendable () -> [InstallRegistry.Record] = { [] }) {
        self.protection = protection
        self.registered = registered
        self.roots = roots.map { root in
            let directory = root.standardizedFileURL
            return directory.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent(directory.lastPathComponent, isDirectory: true)
        }
    }

    public func scan() -> InstalledInventory {
        var apps: [InstalledApp] = []
        var inaccessibleFolders: [URL] = []
        let known = registered()
        for root in Set(roots) {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: root.path)) != nil {
                inaccessibleFolders.append(root)
                continue
            }
            do {
                let children = try FileManager.default.contentsOfDirectory(
                    at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
                )
                apps += children.compactMap { inspect($0.lastPathComponent, in: root, registered: known) }
            } catch let error as NSError {
                if error.domain != NSCocoaErrorDomain || error.code != NSFileReadNoSuchFileError {
                    inaccessibleFolders.append(root)
                }
            }
        }
        apps.sort {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.bundleURL.path < $1.bundleURL.path : order == .orderedAscending
        }
        return InstalledInventory(apps: apps, inaccessibleFolders: inaccessibleFolders)
    }

    public func revalidate(_ app: InstalledApp) -> Bool {
        roots.contains(app.root) && inspect(app.bundleURL.lastPathComponent, in: app.root,
                                            registered: registered()) == app
    }

    public func confirmedInstallation(of package: IPAPreflight) -> InstalledApp? {
        scan().apps.first { app in
            app.layout == .wrapped && app.bundleID == package.bundleID && app.version == package.version &&
                app.build == package.build && checkInstalledExecutable(app, expectedName: package.executableName) { handle in
                    let digest = try? FileDigest.read(handle, limit: package.executableSize)
                    return digest == package.executableDigest
                }
        }
    }

    /// The copy Luna just placed must still carry the same executable bytes and identity.
    public func confirm(_ app: InstalledApp, bundleID: String, executableName: String,
                        executableDigest: SHA256.Digest, limit: Int) -> Bool {
        app.bundleID == bundleID && checkInstalledExecutable(app, expectedName: executableName) { handle in
            let digest = try? FileDigest.read(handle, limit: limit)
            return digest == executableDigest
        }
    }

    public func waitForInstallation(of package: IPAPreflight, timeout: Duration = .seconds(180),
                                    interval: Duration = .seconds(1)) async throws -> InstalledApp {
        try await waitForApp(timeout: timeout, interval: interval) { confirmedInstallation(of: package) }
    }

    public func waitForStoreInstallation(bundleID: String) async throws -> InstalledApp {
        try await waitForApp(timeout: .seconds(300), interval: .seconds(1)) {
            scan().apps.first {
                $0.layout == .wrapped && $0.bundleID == bundleID &&
                    checkInstalledExecutable($0, expectedName: nil) { _ in true }
            }
        }
    }

    private func checkInstalledExecutable(_ app: InstalledApp, expectedName: String?,
                                          verify: (FileHandle) -> Bool) -> Bool {
        let rootDescriptor = open(app.root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard rootDescriptor >= 0 else { return false }
        defer { close(rootDescriptor) }
        let matches: Bool? = withDirectory(rootDescriptor, app.bundleURL.lastPathComponent) { descriptor in
            var entry = stat()
            guard fstat(descriptor, &entry) == 0, FileIdentity(entry) == app.identity else { return nil }
            return checkExecutable(app, descriptor: descriptor, expectedName: expectedName, verify: verify)
        }
        return matches == true && revalidate(app)
    }

    private func checkExecutable(_ app: InstalledApp, descriptor: Int32, expectedName: String?,
                                 verify: (FileHandle) -> Bool) -> Bool? {
        switch app.layout {
        case .wrapped:
            guard let name = wrappedBundleName(descriptor) else { return nil }
            return withDirectory(descriptor, "Wrapper") { wrapper in
                withDirectory(wrapper, name) { inner in
                    verifyExecutable(inner, expectedName: expectedName, verify: verify)
                }
            }
        case .contents:
            return withDirectory(descriptor, "Contents") { contents in
                withDirectory(contents, "MacOS") { binaries in
                    verifyExecutable(binaries, metadata: contents, expectedName: expectedName, verify: verify)
                }
            }
        case .flat:
            return verifyExecutable(descriptor, expectedName: expectedName, verify: verify)
        }
    }

    /// `metadata` holds Info.plist when it isn't beside the executable.
    private func verifyExecutable(_ directory: Int32, metadata: Int32? = nil, expectedName: String?,
                                  verify: (FileHandle) -> Bool) -> Bool? {
        guard let executable = readPlist(metadata ?? directory)?["CFBundleExecutable"] as? String,
              !executable.isEmpty, !executable.hasPrefix("."), !executable.contains("/"),
              executable.rangeOfCharacter(from: .controlCharacters) == nil,
              expectedName == nil || executable == expectedName else { return nil }
        let fd = openat(directory, executable, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var entry = stat()
        guard fstat(fd, &entry) == 0, entry.st_mode & S_IFMT == S_IFREG,
              entry.st_size > 0, entry.st_mode & 0o111 != 0 else { return false }
        return verify(handle)
    }

    private func waitForApp(timeout: Duration, interval: Duration,
                            probe: () -> InstalledApp?) async throws -> InstalledApp {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        var previous: InstalledApp?
        repeat {
            try Task.checkCancellation()
            if let installed = probe() {
                if installed == previous { return installed }
                previous = installed
            } else {
                previous = nil
            }
            try await Task.sleep(for: interval)
        } while ContinuousClock.now < deadline
        throw IPAError.installUnconfirmed
    }

    /// Allows replacing one installed iOS app with a strictly newer package of the same identity.
    /// Apple's installer performs the replacement. Luna doesn't touch the existing copy or its data.
    public func checkUpdate(_ package: IPAPreflight, replacing app: InstalledApp) throws {
        let protected = protection()
        guard !app.isProtected, !protected.contains(app.bundleID), !protected.contains(package.bundleID) else {
            throw IPAError.protectedApp
        }
        guard package.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame else { throw IPAError.wrongApp }
        guard isUniqueCurrentCopy(app) else { throw IPAError.updateTargetChanged }
        guard isNewerPackage(version: package.version, build: package.build,
                             thanVersion: app.version, build: app.build) else { throw IPAError.notNewer }
    }

    public func isUniqueCurrentCopy(_ app: InstalledApp, requiringCompleteInventory: Bool = false) -> Bool {
        let inventory = scan()
        if requiringCompleteInventory, !inventory.inaccessibleFolders.isEmpty { return false }
        let copies = inventory.apps.filter { $0.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame }
        return copies == [app] && revalidate(app)
    }

    /// Allocated bytes of regular files in this bundle, counting hard-linked files once.
    public func size(of app: InstalledApp) throws -> Int64? {
        guard revalidate(app) else { return nil }
        let root = open(app.root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { return nil }
        defer { close(root) }
        let bundle = openat(root, app.bundleURL.lastPathComponent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard bundle >= 0 else { return nil }
        defer { close(bundle) }
        var information = stat()
        guard fstat(bundle, &information) == 0, FileIdentity(information) == app.identity else { return nil }
        var counted: Set<FileIdentity> = []
        let bytes = try allocatedBytes(bundle, device: information.st_dev, depth: 0, counted: &counted)
        return revalidate(app) ? bytes : nil
    }

    private func allocatedBytes(_ descriptor: Int32, device: Int32, depth: Int,
                                counted: inout Set<FileIdentity>) throws -> Int64? {
        guard depth < 128 else { return nil }
        let copy = fcntl(descriptor, F_DUPFD_CLOEXEC, 0)
        guard copy >= 0 else { return nil }
        guard let directory = fdopendir(copy) else {
            close(copy)
            return nil
        }
        defer { closedir(directory) }
        var total: Int64 = 0
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let entry = readdir(directory) else { return errno == 0 ? total : nil }
            let capacity = Int(entry.pointee.d_namlen) + 1
            let result: Int64? = try withUnsafePointer(to: &entry.pointee.d_name) { name in
                try name.withMemoryRebound(to: CChar.self, capacity: capacity) { name -> Int64? in
                    if strcmp(name, ".") == 0 || strcmp(name, "..") == 0 { return 0 }
                    var item = stat()
                    guard fstatat(descriptor, name, &item, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
                    guard item.st_dev == device else { return 0 }
                    switch item.st_mode & S_IFMT {
                    case S_IFREG:
                        guard item.st_blocks >= 0, item.st_blocks <= Int64.max / 512 else { return nil }
                        return counted.insert(FileIdentity(item)).inserted ? item.st_blocks * 512 : 0
                    case S_IFDIR:
                        let child = openat(descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                        guard child >= 0 else { return nil }
                        defer { close(child) }
                        var opened = stat()
                        guard fstat(child, &opened) == 0, FileIdentity(opened) == FileIdentity(item) else { return nil }
                        return try allocatedBytes(child, device: device, depth: depth + 1, counted: &counted)
                    default:
                        return 0
                    }
                }
            }
            guard let result, total <= Int64.max - result else { return nil }
            total += result
        }
    }

    /// Only an app with the same identifier is a true installation conflict. A name collision is
    /// handled by choosing a unique file name, so an iOS app can sit beside a native Mac app.
    public func installationConflict(for package: IPAPreflight) -> Bool {
        scan().apps.contains { $0.bundleID.caseInsensitiveCompare(package.bundleID) == .orderedSame }
    }

    private func inspect(_ filename: String, in root: URL, registered known: [InstallRegistry.Record]) -> InstalledApp? {
        let url = root.appendingPathComponent(filename, isDirectory: true)
        guard url.pathExtension.caseInsensitiveCompare("app") == .orderedSame else { return nil }

        let rootDescriptor = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard rootDescriptor >= 0 else { return nil }
        defer { close(rootDescriptor) }
        return withDirectory(rootDescriptor, filename) { descriptor in
            var directory = stat()
            guard fstat(descriptor, &directory) == 0,
                  let (plist, layout) = bundleMetadata(descriptor) else { return nil }
            let platforms = plist["CFBundleSupportedPlatforms"] as? [String]
            let isIOS = platforms?.contains("iPhoneOS") ?? (plist["LSRequiresIPhoneOS"] as? Bool == true)
            // Converted bundles retain their iPhone build metadata even after their supported
            // platform is changed to macOS. Require both mobile build and device-family evidence;
            // a registry entry remains useful for older conversions with missing metadata.
            let mobileBuild = (plist["DTPlatformName"] as? String)?.lowercased() == "iphoneos"
            let families = plist["UIDeviceFamily"] as? [Int] ?? []
            let convertedMobile = platforms?.contains("MacOSX") == true && mobileBuild &&
                families.contains(where: { $0 == 1 || $0 == 2 })
            guard plist["CFBundlePackageType"] as? String == "APPL",
                  let bundleID = plist["CFBundleIdentifier"] as? String, isBundleIdentifier(bundleID) else { return nil }
            guard isIOS || convertedMobile ||
                    known.contains(where: { $0.matches(bundleID: bundleID, url: url, entry: directory) })
            else { return nil }
            // The newest record for this exact copy says how and when Luna installed it.
            let record = known.filter { $0.matches(bundleID: bundleID, url: url, entry: directory) }
                .max { $0.date < $1.date }
            let name = nonempty(plist["CFBundleDisplayName"])
                ?? nonempty(plist["CFBundleName"])
                ?? url.deletingPathExtension().lastPathComponent
            return InstalledApp(bundleURL: url, bundleID: bundleID, name: name,
                                version: nonempty(plist["CFBundleShortVersionString"]),
                                build: nonempty(plist["CFBundleVersion"]), layout: layout,
                                added: Date(timeIntervalSince1970: TimeInterval(directory.st_birthtimespec.tv_sec)),
                                isProtected: protection().contains(bundleID),
                                root: root, identity: FileIdentity(directory),
                                storeVersion: record?.storeVersion,
                                storeInstallDate: record?.fromAppStore == true ? record?.date : nil)
        }
    }

    private func bundleMetadata(_ descriptor: Int32) -> ([String: Any], InstalledApp.Layout)? {
        var item = stat()
        if fstatat(descriptor, "WrappedBundle", &item, AT_SYMLINK_NOFOLLOW) == 0 {
            guard item.st_mode & S_IFMT == S_IFLNK,
                  let name = wrappedBundleName(descriptor),
                  let plist = withDirectory(descriptor, "Wrapper", { wrapper in
                      withDirectory(wrapper, name, readPlist)
                  }) else { return nil }
            return (plist, .wrapped)
        }
        if fstatat(descriptor, "Contents", &item, AT_SYMLINK_NOFOLLOW) == 0 {
            guard let plist = withDirectory(descriptor, "Contents", readPlist) else { return nil }
            return (plist, .contents)
        }
        return readPlist(descriptor).map { ($0, .flat) }
    }

    private func wrappedBundleName(_ descriptor: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 1024)
        let count = buffer.withUnsafeMutableBytes {
            readlinkat(descriptor, "WrappedBundle", $0.baseAddress?.assumingMemoryBound(to: CChar.self), $0.count)
        }
        guard count > 0, count < buffer.count,
              let target = String(bytes: buffer.prefix(count), encoding: .utf8),
              target.hasPrefix("Wrapper/") else { return nil }
        let name = String(target.dropFirst("Wrapper/".count))
        guard !name.contains("/"), !name.hasPrefix("."), name.lowercased().hasSuffix(".app") else { return nil }
        return name
    }

    private func withDirectory<T>(_ parent: Int32, _ name: String, _ read: (Int32) -> T?) -> T? {
        let descriptor = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        return read(descriptor)
    }

    private func readPlist(_ directory: Int32) -> [String: Any]? {
        var expected = stat()
        let limit = 1024 * 1024
        guard fstatat(directory, "Info.plist", &expected, AT_SYMLINK_NOFOLLOW) == 0,
              expected.st_mode & S_IFMT == S_IFREG,
              expected.st_size > 0, expected.st_size <= limit else { return nil }
        let descriptor = openat(directory, "Info.plist", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, opened.st_mode & S_IFMT == S_IFREG,
              FileIdentity(expected) == FileIdentity(opened),
              let data = try? file.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    private func nonempty(_ value: Any?) -> String? {
        guard let string = value as? String, string.utf8.count <= 512,
              string.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// A later marketing version, or the same version with a later build.
public func isNewerPackage(version: String, build: String, thanVersion: String?, build installedBuild: String?) -> Bool {
    switch CatalogVersionStatus.compare(installed: thanVersion, listed: version) {
    case .newer: true
    case .same: CatalogVersionStatus.compare(installed: installedBuild, listed: build) == .newer
    case .older, .unknown: false
    }
}

public enum CatalogVersionStatus: Equatable, Sendable {
    case newer, same, older, unknown

    /// A catalog marketing version with a different component shape may use a different
    /// numbering scheme. In particular, a single integer is not safely ordered against
    /// a dotted version without additional metadata.
    public static func compareCatalog(installed: String?, listed: String?) -> Self {
        guard let local = components(installed), let remote = components(listed),
              (local.count == 1) == (remote.count == 1) else { return .unknown }
        return compare(installed: installed, listed: listed)
    }

    public static func compare(installed: String?, listed: String?) -> Self {
        guard let installed = components(installed), let listed = components(listed) else { return .unknown }
        for index in 0..<max(installed.count, listed.count) {
            let local = index < installed.count ? installed[index] : 0
            let remote = index < listed.count ? listed[index] : 0
            if remote != local { return remote > local ? .newer : .older }
        }
        return .same
    }

    private static func components(_ value: String?) -> [UInt64]? {
        guard let original = value, original.utf8.count <= 64 else { return nil }
        // The public catalog sometimes prefixes a marketing version with "v".
        let value = original.first.map { $0 == "v" || $0 == "V" } == true ? String(original.dropFirst()) : original
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part -> UInt64? in
            guard part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return UInt64(part)
        }
        return !numbers.isEmpty && numbers.count == parts.count ? numbers : nil
    }
}
