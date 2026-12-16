import Darwin
import Foundation

/// What creating the enrollment and installing apps need, read without administrator access.
///
/// macOS writes its App Store enrollment record only after an iPhone or iPad app has been installed
/// from the Mac App Store and opened once. That record is readable only as administrator, so Luna
/// checks for the app itself: App Store copies keep the original app inside `Wrapper` with its
/// `SC_Info` licenses and `iTunesMetadata.plist`. Apps Luna converts have neither.
public struct SetupReadiness: Equatable, Sendable {
    /// A small, free iPhone app that runs on Apple silicon Macs, suggested when no App Store iPhone or
    /// iPad app is installed. Any other iPhone or iPad app from the Mac App Store works as well.
    public static let suggestedApp = (name: "Currency Converter", size: "about 10 MB",
                                      url: URL(string: "macappstore://apps.apple.com/us/app/id1457309557")!)

    public var appleSilicon: Bool
    public var supportedSystem: Bool
    public var administrator: Bool
    public var freeBytes: Int64?
    /// Names of iPhone and iPad apps installed from the Mac App Store.
    public var appStoreMobileApps: [String]

    public static let neededFreeBytes: Int64 = 2_000_000_000

    public init(appleSilicon: Bool, supportedSystem: Bool, administrator: Bool, freeBytes: Int64?,
                appStoreMobileApps: [String]) {
        self.appleSilicon = appleSilicon
        self.supportedSystem = supportedSystem
        self.administrator = administrator
        self.freeBytes = freeBytes
        self.appStoreMobileApps = appStoreMobileApps
    }

    public var hasMobileApp: Bool { !appStoreMobileApps.isEmpty }
    public var enoughSpace: Bool { (freeBytes ?? .max) >= Self.neededFreeBytes }

    /// Reads this Mac.
    public static func current(folders: [URL] = SetupReadiness.applicationFolders) -> SetupReadiness {
        SetupReadiness(appleSilicon: isAppleSilicon,
                       supportedSystem: ProcessInfo.processInfo.isOperatingSystemAtLeast(
                           .init(majorVersion: 14, minorVersion: 0, patchVersion: 0)),
                       administrator: isAdministrator(),
                       freeBytes: freeSpace(),
                       appStoreMobileApps: appStoreMobileApps(in: folders))
    }

    public static var applicationFolders: [URL] {
        [URL(fileURLWithPath: "/Applications", isDirectory: true),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]
    }

    static var isAppleSilicon: Bool {
        var supported: Int32 = 0
        var size = MemoryLayout.size(ofValue: supported)
        return sysctlbyname("hw.optional.arm64", &supported, &size, nil, 0) == 0 && supported == 1
    }

    /// Whether the signed-in person belongs to the `admin` group, so their own password works.
    static func isAdministrator(user: String = NSUserName()) -> Bool {
        guard let group = getgrnam("admin") else { return false }
        let adminID = group.pointee.gr_gid
        let base = getpwnam(user)?.pointee.pw_gid ?? getgid()
        // -1 means the list didn't fit; accounts on a managed Mac can belong to many groups.
        var capacity: Int32 = 64
        while capacity <= 4096 {
            var count = capacity
            var groups = [gid_t](repeating: 0, count: Int(count))
            let result = groups.withUnsafeMutableBufferPointer { buffer in
                buffer.baseAddress!.withMemoryRebound(to: Int32.self, capacity: buffer.count) {
                    getgrouplist(user, Int32(bitPattern: base), $0, &count)
                }
            }
            if result != -1 { return groups.prefix(Int(count)).contains(adminID) }
            capacity *= 2
        }
        return false
    }

    static func freeSpace() -> Int64? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// App Store iPhone and iPad apps, by display name: `X.app/Wrapper/iTunesMetadata.plist` beside an
    /// inner app that carries `SC_Info`.
    static func appStoreMobileApps(in folders: [URL]) -> [String] {
        let manager = FileManager.default
        var names: [String] = []
        for folder in folders {
            guard let items = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                options: [.skipsHiddenFiles]) else { continue }
            for app in items where app.pathExtension == "app" {
                let wrapper = app.appendingPathComponent("Wrapper", isDirectory: true)
                guard manager.fileExists(atPath: wrapper.appendingPathComponent("iTunesMetadata.plist").path),
                      let inner = try? manager.contentsOfDirectory(at: wrapper, includingPropertiesForKeys: nil),
                      inner.contains(where: {
                          $0.pathExtension == "app"
                              && manager.fileExists(atPath: $0.appendingPathComponent("SC_Info").path)
                      })
                else { continue }
                names.append(app.deletingPathExtension().lastPathComponent)
            }
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
