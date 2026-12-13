import Darwin
import Foundation
import MachO

public enum CatalystLibraryRepairError: LocalizedError, Equatable {
    case noRoom, unreadable, signing

    public var errorDescription: String? {
        switch self {
        case .noRoom: "The app’s main program has no room for the extra library search path it needs on a Mac."
        case .unreadable: "Luna couldn’t read the app’s main program to check its libraries."
        case .signing: "Luna couldn’t sign the app again after adding the library search path."
        }
    }
}

/// Lets converted apps find Swift's iPhone-side system libraries.
///
/// On a Mac, Swift overlays such as `libswiftCoreNFC.dylib` exist only as Mac Catalyst copies in
/// `/System/iOSSupport/usr/lib/swift`. Apps and their bundled frameworks often load them as
/// `@rpath/libswift….dylib` with only `/usr/lib/swift` as a search path, which dyld doesn't map to
/// that folder, so the app is killed at launch with "Library not loaded". UnfairPlay rewrites only
/// `libswiftUIKit`. Adding the folder as a search path of the main executable covers every image the
/// app loads, because dyld also searches the main executable's paths.
public enum CatalystLibraryRepair {
    public static let searchPath = "/System/iOSSupport/usr/lib/swift"

    public enum Outcome: Equatable, Sendable {
        /// Nothing referenced a Swift library the app doesn't carry, or the path was already there.
        case unchanged
        /// The search path was added for these libraries and the app signed again.
        case repaired(libraries: [String])
    }

    /// Checks the app and, if needed, adds the search path and signs the app again in place.
    @discardableResult
    public static func repair(app: URL, sign: Bool = true) throws -> Outcome {
        let missing = missingSwiftLibraries(in: app)
        guard !missing.isEmpty else { return .unchanged }
        let executable = try ApplicationInstall.executableURL(in: app)
        guard var data = try? Data(contentsOf: executable) else { throw CatalystLibraryRepairError.unreadable }
        guard try !rpaths(in: data).contains(searchPath) else { return .unchanged }
        try addRPath(searchPath, to: &data)
        try data.write(to: executable, options: .atomic)
        if sign { try resign(app) }
        return .repaired(libraries: missing)
    }

    /// Whether the app would be changed by `repair`.
    public static func needsRepair(app: URL) -> Bool {
        guard !missingSwiftLibraries(in: app).isEmpty,
              let executable = try? ApplicationInstall.executableURL(in: app),
              let data = try? Data(contentsOf: executable),
              let paths = try? rpaths(in: data) else { return false }
        return !paths.contains(searchPath)
    }

    /// Whether macOS has this Swift library only as a Catalyst copy: not in `/usr/lib/swift`, where the
    /// app already searches, but in `/System/iOSSupport/usr/lib/swift`. Read from this Mac's shared
    /// cache, so it follows whatever macOS the app is installed on.
    public static func onlyInCatalyst(_ name: String) -> Bool {
        !_dyld_shared_cache_contains_path("/usr/lib/swift/\(name)")
            && _dyld_shared_cache_contains_path("\(searchPath)/\(name)")
    }

    /// `@rpath/libswift….dylib` names any Mach-O in the app loads, that the app doesn't contain and that
    /// macOS has only in the Catalyst folder.
    static func missingSwiftLibraries(in app: URL) -> [String] {
        let manager = FileManager.default
        guard let walker = manager.enumerator(at: app, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                              options: []) else { return [] }
        var bundled = Set<String>()
        var referenced = Set<String>()
        for case let file as URL in walker {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            bundled.insert(file.lastPathComponent)
            guard (values.fileSize ?? 0) >= 32, let header = headerCommands(of: file) else { continue }
            for name in header where name.hasPrefix("@rpath/libswift") && name.hasSuffix(".dylib") {
                referenced.insert(String(name.dropFirst("@rpath/".count)))
            }
        }
        return referenced.subtracting(bundled).filter(onlyInCatalyst).sorted()
    }

    /// Library names loaded by a thin 64-bit Mach-O, read from its header only.
    static func headerCommands(of file: URL) -> [String]? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 32), head.count == 32,
              word(head, 0) == MH_MAGIC_64 else { return nil }
        let size = Int(word(head, 20))
        guard size > 0, size <= 4 * 1024 * 1024, let body = try? handle.read(upToCount: size), body.count == size
        else { return nil }
        return try? libraries(inCommands: body)
    }

    static func libraries(inCommands commands: Data) throws -> [String] {
        var names: [String] = []
        try forEachCommand(commands, base: 0) { kind, start, size in
            // LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB, LC_LAZY_LOAD_DYLIB, LC_LOAD_UPWARD_DYLIB
            guard [0xc, 0x8000_0018, 0x8000_001f, 0x20, 0x8000_0023].contains(kind) else { return }
            names.append(try string(in: commands, command: start, size: size, offsetAt: 8))
        }
        return names
    }

    static func rpaths(in data: Data) throws -> [String] {
        let end = try commandsEnd(data)
        var paths: [String] = []
        try forEachCommand(data.subdata(in: 32..<end), base: 0) { kind, start, size in
            guard kind == 0x8000_001c else { return }
            paths.append(try string(in: data.subdata(in: 32..<end), command: start, size: size, offsetAt: 8))
        }
        return paths
    }

    /// Appends an LC_RPATH into the zero padding between the load commands and the first section
    /// or file-backed segment. Never moves code or data.
    static func addRPath(_ path: String, to data: inout Data) throws {
        let end = try commandsEnd(data)
        let bytes = Array(path.utf8)
        let size = (12 + bytes.count + 1 + 7) & ~7
        var firstData = data.count
        try forEachCommand(data.subdata(in: 32..<end), base: 32) { kind, start, _ in
            guard kind == 0x19 else { return } // LC_SEGMENT_64
            let fileOffset = Int(qword(data, start + 40))
            let fileSize = qword(data, start + 48)
            if fileOffset > 0, fileSize > 0 { firstData = min(firstData, fileOffset) }
            let sections = Int(word(data, start + 64))
            for index in 0..<sections {
                let section = start + 72 + index * 80
                let type = word(data, section + 64) & 0xff
                let offset = Int(word(data, section + 48))
                // Zero-fill sections take no file space.
                if offset > 0, type != 0x1, type != 0xc, type != 0x12, qword(data, section + 40) > 0 {
                    firstData = min(firstData, offset)
                }
            }
        }
        guard end + size <= firstData, data[end..<(end + size)].allSatisfy({ $0 == 0 }) else {
            throw CatalystLibraryRepairError.noRoom
        }
        var command = [UInt8](repeating: 0, count: size)
        put(&command, 0, 0x8000_001c)
        put(&command, 4, UInt32(size))
        put(&command, 8, 12)
        command.replaceSubrange(12..<(12 + bytes.count), with: bytes)
        data.replaceSubrange(end..<(end + size), with: command)
        var header = Array(data[0..<32])
        put(&header, 16, word(data, 16) + 1)
        put(&header, 20, word(data, 20) + UInt32(size))
        data.replaceSubrange(0..<32, with: header)
    }

    /// Signs the app bundle again, ad hoc, keeping the entitlements UnfairPlay gave it.
    static func resign(_ app: URL) throws {
        let environment = ProcessRunner.environment(home: FileManager.default.homeDirectoryForCurrentUser,
                                                    temporary: FileManager.default.temporaryDirectory)
        let codesign = URL(fileURLWithPath: "/usr/bin/codesign")
        let signed = try? ProcessRunner.run(codesign, arguments: [
            "--force", "--sign", "-", "--timestamp=none", "--preserve-metadata=entitlements,flags", app.path,
        ], environment: environment, timeout: .seconds(120))
        let verified = try? ProcessRunner.run(codesign, arguments: ["--verify", "--deep", "--strict", app.path],
                                              environment: environment, timeout: .seconds(120))
        guard signed?.status == 0, verified?.status == 0 else { throw CatalystLibraryRepairError.signing }
    }

    // MARK: Mach-O helpers

    private static func commandsEnd(_ data: Data) throws -> Int {
        guard data.count >= 32, word(data, 0) == MH_MAGIC_64 else { throw CatalystLibraryRepairError.unreadable }
        let end = 32 + Int(word(data, 20))
        guard end <= data.count else { throw CatalystLibraryRepairError.unreadable }
        return end
    }

    private static func forEachCommand(_ commands: Data, base: Int,
                                       _ body: (_ kind: UInt32, _ start: Int, _ size: Int) throws -> Void) throws {
        var cursor = 0
        while cursor + 8 <= commands.count {
            let kind = word(commands, cursor)
            let size = Int(word(commands, cursor + 4))
            guard size >= 8, cursor + size <= commands.count else { throw CatalystLibraryRepairError.unreadable }
            try body(kind, base + cursor, size)
            cursor += size
        }
    }

    private static func string(in commands: Data, command start: Int, size: Int, offsetAt: Int) throws -> String {
        let offset = Int(word(commands, start + offsetAt))
        guard offset >= 12, offset < size else { throw CatalystLibraryRepairError.unreadable }
        let bytes = commands[(commands.startIndex + start + offset)..<(commands.startIndex + start + size)]
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func word(_ data: Data, _ offset: Int) -> UInt32 {
        let start = data.startIndex + offset
        return data[start..<(start + 4)].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    }

    private static func qword(_ data: Data, _ offset: Int) -> UInt64 {
        let start = data.startIndex + offset
        return data[start..<(start + 8)].withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
    }

    private static func put(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt32) {
        withUnsafeBytes(of: value.littleEndian) { bytes.replaceSubrange(offset..<(offset + 4), with: $0) }
    }
}
