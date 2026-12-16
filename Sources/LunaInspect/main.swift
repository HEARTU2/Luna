import Darwin
import Foundation
import LunaCore

@main
struct Inspect {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        do {
            switch arguments.first {
            case "catalog" where arguments.count == 2, "availability" where arguments.count == 2:
                let query = try CatalogQuery(arguments[1])
                let catalog = AppleCatalog()
                let results = try await catalog.find(query)
                for app in results {
                    if arguments[0] == "availability" {
                        print("\(app.id)\t\(try await catalog.macAvailability(for: app))")
                    } else {
                        print("\(app.id)\t\(app.bundleID)\t\(app.version ?? "unknown")\t\(app.name)")
                    }
                }
                if results.isEmpty { print("No matching iPhone or iPad listings.") }
            case "ipa" where arguments.count == 2:
                let report = try IPAPreflight.inspect(URL(fileURLWithPath: arguments[1]))
                print("\(report.bundleID)\t\(report.version)\t\(report.build)\t\(report.memberCount) members\t\(report.executableCount) Mach-O files\t\(report.encrypted ? "encrypted" : "clear")")
            case "inventory" where arguments.count == 1:
                let support = URL.applicationSupportDirectory.appendingPathComponent("Luna", isDirectory: true)
                let registry = InstallRegistry(url: support.appendingPathComponent("installs.json"))
                let inventory = InstalledAppScanner(registered: { registry.records() }).scan()
                for app in inventory.apps {
                    print("\(app.bundleID)\t\(app.version ?? "unknown")\t\(app.build ?? "unknown")\t\(app.layout.rawValue)")
                }
                if !inventory.inaccessibleFolders.isEmpty {
                    fail("Some application folders could not be read.", code: 1)
                }
            case "updates" where arguments.count <= 2:
                // Read-only: compares installed apps with the catalog and prints the result. Saves nothing.
                var storefront = Storefront.us
                if arguments.count == 2 {
                    guard let chosen = Storefront(arguments[1]) else {
                        fail("Unknown storefront “\(arguments[1])”. Use a two-letter country code such as us.", code: 2)
                    }
                    storefront = chosen
                }
                let support = URL.applicationSupportDirectory.appendingPathComponent("Luna", isDirectory: true)
                let registry = InstallRegistry(url: support.appendingPathComponent("installs.json"))
                let apps = InstalledAppScanner(registered: { registry.records() }).scan().apps
                let report = try await UpdateChecker().check(apps, storefront: storefront)
                for update in report.updates {
                    print("newer\t\(update.bundleID)\t\(update.installedVersion) -> \(update.listedVersion)")
                }
                for app in report.uncompared ?? [] {
                    print("uncompared\t\(app.name)\t\(app.reason.rawValue)")
                }
                print(report.summary(applicable: report.updates.count))
            case "executable" where arguments.count == 2:
                let slices = try MachOInspector.inspect(URL(fileURLWithPath: arguments[1]))
                for slice in slices {
                    let platforms = slice.platforms.map { $0.name + ($0.usesLegacyCommand ? " (legacy)" : "") }
                    let deployment = platforms.isEmpty ? "unspecified" : platforms.joined(separator: ", ")
                    print("\(slice.architecture)\t\(deployment)\t\(slice.encryption.rawValue)")
                }
            case "fetch-helpers" where arguments.count == 2:
                // Used when building the app: each tool and its license are downloaded, or kept if the
                // copy already in the folder still matches its pin.
                let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for tool in Helpers.all {
                    try await Helpers.fetchForBundling(tool, into: folder)
                    print("\(tool.displayName) \(tool.version)\tverified")
                }
            case "verify-helpers" where arguments.count == 2:
                try Helpers.verifyBundle(in: URL(fileURLWithPath: arguments[1], isDirectory: true))
                for tool in Helpers.all { print("\(tool.displayName) \(tool.version)\tmatches its pin") }
            default:
                fail("Usage: luna-inspect inventory | updates ['<country code>'] | catalog '<name or App Store URL>' | availability '<App Store URL>' | ipa '<IPA file>' | executable '<Mach-O file>' | fetch-helpers '<folder>' | verify-helpers '<folder>'", code: 2)
            }
        } catch {
            fail(error.localizedDescription, code: 1)
        }
    }

    private static func fail(_ message: String, code: Int32) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(code)
    }
}
