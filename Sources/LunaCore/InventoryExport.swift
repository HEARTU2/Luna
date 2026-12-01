import Foundation

public enum InventoryExport: String, CaseIterable, Identifiable, Sendable {
    case csv, json

    public var id: String { rawValue }

    public func encode(_ apps: [InstalledApp], notes: [String: String]? = nil) throws -> Data {
        let rows = apps.map { app in
            Row(name: app.name, bundleIdentifier: app.bundleID, version: app.version, build: app.build,
                layout: app.layout.rawValue, protected: app.isProtected,
                compatibilityNote: notes?[app.bundleID.lowercased()])
        }
        switch self {
        case .csv:
            let headers = ["Name", "Bundle Identifier", "Version", "Build", "Layout", "Protected"]
                + (notes == nil ? [] : ["Compatibility Note"])
            let lines = rows.map { row in
                let fields = [row.name, row.bundleIdentifier, row.version ?? "", row.build ?? "",
                              row.layout, row.protected ? "Yes" : "No"]
                    + (notes == nil ? [] : [row.compatibilityNote ?? ""])
                return fields.map(Self.csvField).joined(separator: ",")
            }
            return Data(([headers.joined(separator: ",")] + lines).joined(separator: "\r\n").appending("\r\n").utf8)
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(rows)
        }
    }

    private static func csvField(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        let formula = trimmed.first.map { "=+-@＝＋－＠".contains($0) } == true ||
            value.first.map { "\t\r\n".contains($0) } == true
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"" + (formula ? "'" : "") + escaped + "\""
    }

    private struct Row: Encodable {
        let name: String
        let bundleIdentifier: String
        let version: String?
        let build: String?
        let layout: String
        let protected: Bool
        let compatibilityNote: String?
    }
}
