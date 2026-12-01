import Foundation
import LunaCore
import Testing

@Test func inventoryReadsNativeAndWrappedIOSLayouts() throws {
    try withInventory { root, scanner in
        let apps = FileManager.default
        let wrapper = root.appendingPathComponent("Alpha.app")
        try metadata(at: wrapper.appendingPathComponent("Wrapper/Inner.app"), id: "example.alpha", platforms: ["iPhoneOS"])
        try apps.createSymbolicLink(atPath: wrapper.appendingPathComponent("WrappedBundle").path,
                                    withDestinationPath: "Wrapper/Inner.app")
        try metadata(at: root.appendingPathComponent("Bravo.app/Contents"), id: "example.bravo", platforms: ["iPhoneOS"])
        try metadata(at: root.appendingPathComponent("Charlie.app"), id: "example.charlie")
        try metadata(at: root.appendingPathComponent("Mac.app/Contents"), id: "example.mac", platforms: ["MacOSX"])
        try metadata(at: root.appendingPathComponent("Simulator.app"), id: "example.sim", platforms: ["iPhoneSimulator"])
        try metadata(at: root.appendingPathComponent("Nested/Hidden.app"), id: "example.hidden")
        try metadata(at: root.appendingPathComponent("Broken.app"), id: "invalid/id")
        let inventory = scanner.scan()
        #expect(inventory.inaccessibleFolders.isEmpty)
        #expect(inventory.apps.map(\.name) == ["Alpha", "Bravo", "Charlie"])
        #expect(inventory.apps.map(\.layout) == [.wrapped, .contents, .flat])
        #expect(inventory.apps.first?.version == "1.2")
        #expect(inventory.apps.first?.build == "25")
        #expect(inventory.apps.first?.bundleURL.lastPathComponent == "Alpha.app")
    }
}

@Test func inventoryRecognizesConvertedMobileEvidenceWithoutRegistry() throws {
    try withInventory { root, scanner in
        let converted = root.appendingPathComponent("Converted.app")
        try metadata(at: converted, id: "example.converted", platforms: ["MacOSX"])
        let path = converted.appendingPathComponent("Info.plist")
        var fields = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: path), format: nil) as? [String: Any])
        fields.removeValue(forKey: "LSRequiresIPhoneOS")
        fields["DTPlatformName"] = "iphoneos"
        fields["UIDeviceFamily"] = [1, 2]
        try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0).write(to: path)
        #expect(scanner.scan().apps.map(\.bundleID) == ["example.converted"])
        fields.removeValue(forKey: "UIDeviceFamily")
        try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0).write(to: path)
        #expect(scanner.scan().apps.isEmpty)
    }
}

@Test func inventoryRejectsEscapesAndSymlinks() throws {
    try withInventory { root, scanner in
        let apps = FileManager.default
        let external = root.appendingPathComponent("External")
        try metadata(at: external.appendingPathComponent("Inner.app"), id: "example.escape")
        func link(_ from: String, _ to: String) throws {
            try apps.createSymbolicLink(atPath: root.appendingPathComponent(from).path, withDestinationPath: to)
        }
        try link("Linked.app", "External/Inner.app")
        try apps.createDirectory(at: root.appendingPathComponent("Escape.app"), withIntermediateDirectories: true)
        try link("Escape.app/Wrapper", "../External")
        try link("Escape.app/WrappedBundle", "Wrapper/Inner.app")
        try apps.createDirectory(at: root.appendingPathComponent("Traversal.app/Wrapper"), withIntermediateDirectories: true)
        try link("Traversal.app/WrappedBundle", "Wrapper/../../External/Inner.app")
        try apps.createDirectory(at: root.appendingPathComponent("InnerLink.app/Wrapper"), withIntermediateDirectories: true)
        try link("InnerLink.app/WrappedBundle", "Wrapper/Inner.app")
        try link("InnerLink.app/Wrapper/Inner.app", "../../External/Inner.app")
        try apps.createDirectory(at: root.appendingPathComponent("Plist.app"), withIntermediateDirectories: true)
        try link("Plist.app/Info.plist", "../External/Inner.app/Info.plist")
        try apps.createDirectory(at: root.appendingPathComponent("Contents.app"), withIntermediateDirectories: true)
        try link("Contents.app/Contents", "../External/Inner.app")
        try link("OtherApplications", "External")
        #expect(scanner.scan().apps.isEmpty)
        let linkedInventory = InstalledAppScanner(roots: [root.appendingPathComponent("OtherApplications")]).scan()
        #expect(linkedInventory.apps.isEmpty)
        #expect(linkedInventory.inaccessibleFolders.count == 1)
    }
}

@Test func actionsRequireSameBundleAndRespectProtection() throws {
    try withInventory { root, _ in
        let scanner = InstalledAppScanner(roots: [root], protection: { ProtectedApps(["Example.Kept"]) })
        let target = root.appendingPathComponent("Example.app")
        try metadata(at: target, id: "example.fixture")
        try metadata(at: root.appendingPathComponent("Kept.app"), id: "example.kept")
        let original = try #require(scanner.scan().apps.first)
        #expect(original.canMoveToTrash)
        #expect(scanner.revalidate(original))
        let kept = try #require(scanner.scan().apps.last)
        #expect(kept.isProtected)
        #expect(!kept.canMoveToTrash)
        try FileManager.default.moveItem(at: target, to: root.appendingPathComponent("Original"))
        try metadata(at: target, id: "example.fixture")
        #expect(!scanner.revalidate(original))
    }
}

private func withInventory(_ verify: (URL, InstalledAppScanner) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    try verify(root, InstalledAppScanner(roots: [root]))
}

private func metadata(at directory: URL, id: String, platforms: [String]? = nil) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var info: [String: Any] = [
        "CFBundleIdentifier": id,
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "1.2",
        "CFBundleVersion": "25",
        "LSRequiresIPhoneOS": true,
    ]
    if let platforms { info["CFBundleSupportedPlatforms"] = platforms }
    let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
    try data.write(to: directory.appendingPathComponent("Info.plist"))
}
