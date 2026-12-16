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
        /// Nothing needed changing.
        case unchanged
        /// The app was changed and signed again.
        case repaired(Changes)
    }

    public struct Changes: Equatable, Sendable {
        /// Swift libraries that now resolve through the added search path.
        public var libraries: [String] = []
        /// System libraries and frameworks this Mac doesn't have, now weak-linked so the app can open.
        public var weakened: [String] = []
        /// Whether the search path was added to the main executable.
        public var addedSearchPath = false

        public var isEmpty: Bool { libraries.isEmpty && weakened.isEmpty && !addedSearchPath }
    }

    /// Checks the app and fixes what would stop it at launch on this Mac, then signs it again in place.
    ///
    /// - `preventive`: also add the Swift search path when nothing needs it yet, so a later macOS that
    ///   moves more libraries there keeps working. Used for new installs; the launch check fixes only
    ///   real problems.
    @discardableResult
    public static func repair(app: URL, preventive: Bool = true, sign: Bool = true) throws -> Outcome {
        let plan = try self.plan(app: app, preventive: preventive)
        guard !plan.changes.isEmpty else { return .unchanged }
        for (file, data) in plan.files { try data.write(to: file, options: .atomic) }
        if sign {
            // Inside out: nested frameworks and libraries first, then the app.
            for item in plan.nestedSignatures.sorted(by: { $0.pathComponents.count > $1.pathComponents.count }) {
                try resign(item, deep: false)
            }
            try resign(app, deep: true)
        }
        return .repaired(plan.changes)
    }

    /// Where originals are kept before an in-place repair: one per app, the newest.
    public static var backupFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Luna/Repair Backups", isDirectory: true)
    }

    /// Repairs an installed app without touching it until the repaired copy is signed and verified:
    /// a clone is repaired beside it, the original moves to `backups`, and the clone takes its place.
    /// Any failure leaves the original where it was. Returns the outcome and the kept original.
    ///
    /// `beforeSwap` runs once the repaired copy is ready; throwing from it stops before anything moves.
    public static func repairInPlace(app: URL, backups: URL = backupFolder,
                                     beforeSwap: () throws -> Void = {}) throws -> (Outcome, backup: URL?) {
        guard needsRepair(app: app) else { return (.unchanged, nil) }
        let manager = FileManager.default
        let folder = app.deletingLastPathComponent()
        let token = UUID().uuidString
        let staged = folder.appendingPathComponent(".luna-repair-\(token)-\(app.lastPathComponent)", isDirectory: true)
        defer { try? manager.removeItem(at: staged) }
        // A copy left by a repair that was cut short. The app itself is in place, so it isn't needed.
        for name in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? []
            where repairedName(name) == app.lastPathComponent {
            try? manager.removeItem(at: folder.appendingPathComponent(name))
        }
        try manager.copyItem(at: app, to: staged)
        let outcome = try repair(app: staged, preventive: false)
        guard case .repaired = outcome else { return (.unchanged, nil) }
        try beforeSwap()

        try manager.createDirectory(at: backups, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let backup = backups.appendingPathComponent(app.lastPathComponent, isDirectory: true)
        let older = backups.appendingPathComponent(".old-\(token)-\(app.lastPathComponent)", isDirectory: true)
        let hadOlder = manager.fileExists(atPath: backup.path)
        if hadOlder { try manager.moveItem(at: backup, to: older) }
        do {
            try manager.moveItem(at: app, to: backup)
        } catch {
            if hadOlder { try? manager.moveItem(at: older, to: backup) }
            throw error
        }
        do {
            try manager.moveItem(at: staged, to: app)
        } catch {
            // Put the original back; the app must never be left missing.
            try? manager.moveItem(at: backup, to: app)
            if hadOlder { try? manager.moveItem(at: older, to: backup) }
            throw error
        }
        try? manager.removeItem(at: older)
        return (outcome, backup)
    }

    /// `.luna-repair-<UUID>-Name.app` → `Name.app`.
    static func repairedName(_ name: String) -> String? {
        let prefix = ".luna-repair-"
        guard name.hasPrefix(prefix) else { return nil }
        let rest = name.dropFirst(prefix.count)
        guard rest.count > 37, rest.dropFirst(36).first == "-", UUID(uuidString: String(rest.prefix(36))) != nil else { return nil }
        return String(rest.dropFirst(37))
    }

    /// Whether anything would stop this app at launch that `repair` can fix.
    public static func needsRepair(app: URL) -> Bool {
        guard let plan = try? plan(app: app, preventive: false) else { return false }
        return !plan.changes.isEmpty
    }

    struct Plan {
        var changes = Changes()
        var files: [(URL, Data)] = []
        var nestedSignatures: Set<URL> = []
    }

    static func plan(app: URL, preventive: Bool) throws -> Plan {
        let executable = try ApplicationInstall.executableURL(in: app).standardizedFileURL
        // Extensions and other embedded programs run on their own and can't stop the app from opening, so
        // an installed app isn't changed for them. New installs are prepared throughout.
        let images = machOFiles(in: app).filter { preventive || !isSeparateProgram($0, in: app) }
        let bundledPaths = Set(allFiles(in: app).map { $0.standardizedFileURL.path })
        let bundledNames = Set(bundledPaths.map { ($0 as NSString).lastPathComponent })
        var plan = Plan()
        var missingSwift = Set<String>()
        var swiftUsers: [URL: [String]] = [:]
        for image in images {
            // Headers only; a whole file is read only when it has to change.
            guard let loaded = headerCommands(of: image) else { continue }
            var weakened: [String] = []
            for name in loaded {
                switch availability(of: name, bundledPaths: bundledPaths, bundledNames: bundledNames, app: app) {
                case .available: break
                case .catalystSwift:
                    missingSwift.insert(String(name.dropFirst("@rpath/".count)))
                    swiftUsers[image, default: []].append(name)
                case .missing: weakened.append(name)
                }
            }
            if !weakened.isEmpty, var data = try? Data(contentsOf: image), (try? weakLink(weakened, in: &data)) == true {
                plan.changes.weakened += weakened.map { ($0 as NSString).lastPathComponent }
                plan.files.append((image, data))
                if image.standardizedFileURL != executable { plan.nestedSignatures.formUnion(signingUnits(for: image, app: app)) }
            }
        }
        plan.changes.libraries = missingSwift.sorted()
        plan.changes.weakened = Array(Set(plan.changes.weakened)).sorted()
        // The search path goes on the main executable, whose paths dyld also uses for every image.
        if !missingSwift.isEmpty || preventive {
            let pending = plan.files.first(where: { $0.0.standardizedFileURL == executable })?.1
            var data = try pending ?? Data(contentsOf: executable)
            let current: [String]
            do {
                current = try rpaths(in: data)
            } catch where missingSwift.isEmpty {
                // Preventive only: a program Luna can't read, such as a universal one, stays as it is.
                return plan
            }
            if !current.contains(searchPath) {
                do {
                    try addRPath(searchPath, to: &data)
                    plan.files.removeAll { $0.0.standardizedFileURL == executable }
                    plan.files.append((executable, data))
                    plan.changes.addedSearchPath = true
                } catch CatalystLibraryRepairError.noRoom where missingSwift.isEmpty {
                    // Preventive only: nothing needs it today, so a full header is fine.
                } catch CatalystLibraryRepairError.noRoom {
                    // No room for the path: weak-link those Swift libraries where they're used, so the
                    // app opens and only the features that need them are unavailable.
                    for (image, names) in swiftUsers {
                        var data = try plan.files.first(where: { $0.0 == image })?.1 ?? Data(contentsOf: image)
                        guard (try? weakLink(names, in: &data)) == true else { continue }
                        plan.files.removeAll { $0.0 == image }
                        plan.files.append((image, data))
                        plan.changes.weakened += names.map { ($0 as NSString).lastPathComponent }
                        if image.standardizedFileURL != executable {
                            plan.nestedSignatures.formUnion(signingUnits(for: image, app: app))
                        }
                    }
                    plan.changes.weakened = Array(Set(plan.changes.weakened)).sorted()
                }
            } else {
                plan.changes.libraries = []
            }
        }
        if !plan.changes.addedSearchPath { plan.changes.libraries = [] }
        return plan
    }

    /// Whether a file belongs to an extension, service or app inside the app rather than the app itself.
    static func isSeparateProgram(_ image: URL, in app: URL) -> Bool {
        image.standardizedFileURL.pathComponents.dropFirst(app.standardizedFileURL.pathComponents.count)
            .contains { ["appex", "app", "xpc"].contains(($0 as NSString).pathExtension) }
    }

    enum Availability { case available, catalystSwift, missing }

    /// Whether dyld will find a library the app loads, on this Mac.
    static func availability(of name: String, bundledPaths: Set<String>, bundledNames: Set<String>,
                             app: URL) -> Availability {
        if name.hasPrefix("/") {
            // Catalyst processes also find /System/Library and /usr/lib items under /System/iOSSupport.
            return exists(name) || exists("/System/iOSSupport" + name) ? .available : .missing
        }
        if name.hasPrefix("@rpath/libswift"), name.hasSuffix(".dylib"), !name.dropFirst(7).contains("/") {
            let file = String(name.dropFirst("@rpath/".count))
            if bundledNames.contains(file) || exists("/usr/lib/swift/\(file)") { return .available }
            return exists("\(searchPath)/\(file)") ? .catalystSwift : .missing
        }
        // The app's own frameworks: present if any bundled file ends with the referenced tail.
        guard let slash = name.firstIndex(of: "/") else { return .available }
        let tail = String(name[slash...])
        return bundledPaths.contains { $0.hasSuffix(tail) } ? .available : .missing
    }

    static func exists(_ path: String) -> Bool {
        _dyld_shared_cache_contains_path(path) || FileManager.default.fileExists(atPath: path)
    }

    /// What to sign again for a changed nested image: the file itself when it's a loose library, and every
    /// framework, extension or other bundle around it inside the app, since each one seals its contents.
    static func signingUnits(for image: URL, app: URL) -> [URL] {
        var bundles: [URL] = []
        var candidate = image.deletingLastPathComponent()
        let root = app.standardizedFileURL.path
        while candidate.standardizedFileURL.path.count > root.count {
            if ["framework", "bundle", "appex", "app", "xpc"].contains(candidate.pathExtension) { bundles.append(candidate) }
            candidate = candidate.deletingLastPathComponent()
        }
        // Signing a bundle signs its main executable. Any other library in it needs its own signature.
        if let bundle = bundles.first,
           (try? ApplicationInstall.infoValue("CFBundleExecutable", in: bundle)) == image.lastPathComponent {
            return bundles
        }
        return [image] + bundles
    }

    static func allFiles(in app: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: app, includingPropertiesForKeys: [.isRegularFileKey])
        else { return [] }
        return walker.compactMap { item in
            guard let url = item as? URL,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
            return url
        }
    }

    static func machOFiles(in app: URL) -> [URL] {
        allFiles(in: app).filter { file in
            guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
            defer { try? handle.close() }
            guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return false }
            return word(head, 0) == MH_MAGIC_64
        }
    }

    /// Marks these libraries weak and every symbol imported from them weak, so dyld starts the app
    /// without them. Reads chained fixups (newer toolchains) or bind opcodes (older ones); returns false
    /// when neither can be read.
    static func weakLink(_ names: [String], in data: inout Data) throws -> Bool {
        let end = try commandsEnd(data)
        var ordinal = 0
        var weakOrdinals = Set<Int>()
        var fixups: (offset: Int, size: Int)?
        var binds: [(Int, Int)]?
        var commands: [(start: Int, kind: UInt32)] = []
        try forEachCommand(data.subdata(in: 32..<end), base: 32) { kind, start, size in
            if [0xc, 0x8000_0018, 0x8000_001f, 0x20, 0x8000_0023].contains(kind) {
                ordinal += 1
                let name = try string(in: data, command: start, size: size, offsetAt: 8)
                if kind == 0xc, names.contains(name) { weakOrdinals.insert(ordinal); commands.append((start, kind)) }
            }
            if kind == 0x8000_0034 {
                guard size >= 16 else { throw CatalystLibraryRepairError.unreadable }
                fixups = (Int(word(data, start + 8)), Int(word(data, start + 12)))
            }
            if kind == 0x8000_0022 || kind == 0x22 {
                // LC_DYLD_INFO(_ONLY): bind, weak bind and lazy bind opcode streams.
                guard size >= 48 else { throw CatalystLibraryRepairError.unreadable }
                binds = [(Int(word(data, start + 16)), Int(word(data, start + 20))),
                         (Int(word(data, start + 32)), Int(word(data, start + 36)))]
            }
        }
        guard !weakOrdinals.isEmpty else { return false }
        if fixups == nil, let binds {
            var bytes = [UInt8](data)
            for (offset, size) in binds where size > 0 {
                guard offset >= 0, offset + size <= bytes.count,
                      markWeakImports(in: &bytes, range: offset..<(offset + size), ordinals: weakOrdinals) else { return false }
            }
            for command in commands { put(&bytes, command.start, 0x8000_0018) }
            data = Data(bytes)
            return true
        }
        guard let fixups, fixups.offset + 28 <= data.count else { return false }
        let base = fixups.offset
        let importsOffset = Int(word(data, base + 8))
        let count = Int(word(data, base + 16))
        let format = word(data, base + 20)
        let stride: Int
        switch format {
        case 1: stride = 4
        case 2: stride = 8
        case 3: stride = 16
        default: return false
        }
        guard base + importsOffset + count * stride <= min(data.count, base + fixups.size) else { return false }
        var bytes = [UInt8](data)
        for index in 0..<count {
            let at = base + importsOffset + index * stride
            if format == 3 {
                let value = UInt64(word(data, at)) | UInt64(word(data, at + 4)) << 32
                let library = Int(value & 0xffff)
                guard library < 0xfff0, weakOrdinals.contains(library) else { continue }
                let marked = value | (1 << 16)
                withUnsafeBytes(of: marked.littleEndian) { bytes.replaceSubrange(at..<(at + 8), with: $0) }
            } else {
                let value = word(data, at)
                let library = Int(value & 0xff)
                guard library < 0xf0, weakOrdinals.contains(library) else { continue }
                put(&bytes, at, value | (1 << 8))
            }
        }
        for command in commands { put(&bytes, command.start, 0x8000_0018) }
        data = Data(bytes)
        return true
    }

    /// Sets the weak-import flag on every symbol bound from these library ordinals, in an older
    /// binary's bind opcode stream. Changes flag bits only, so sizes and offsets stay put. False when
    /// the stream can't be read to its end.
    static func markWeakImports(in bytes: inout [UInt8], range: Range<Int>, ordinals: Set<Int>) -> Bool {
        var index = range.lowerBound
        var ordinal = 0
        func uleb() -> Bool {
            var shift = 0
            while index < range.upperBound {
                let byte = bytes[index]; index += 1
                if byte & 0x80 == 0 { return true }
                shift += 7
                if shift > 63 { return false }
            }
            return false
        }
        while index < range.upperBound {
            let byte = bytes[index]
            let at = index
            index += 1
            let immediate = Int(byte & 0x0f)
            switch byte & 0xf0 {
            case 0x00, 0x50, 0x90, 0xb0: break
            case 0x10: ordinal = immediate
            case 0x20:
                var value = 0, shift = 0
                while index < range.upperBound {
                    let next = bytes[index]; index += 1
                    value |= Int(next & 0x7f) << shift
                    if next & 0x80 == 0 { break }
                    shift += 7
                    if shift > 56 { return false }
                }
                ordinal = value
            case 0x30: ordinal = -1   // main executable, flat or weak lookup: never weakened
            case 0x40:
                guard let end = bytes[index..<range.upperBound].firstIndex(of: 0) else { return false }
                if ordinals.contains(ordinal) { bytes[at] = byte | 0x01 }
                index = end + 1
            case 0x60, 0x70, 0x80, 0xa0: guard uleb() else { return false }
            case 0xc0: guard uleb(), uleb() else { return false }
            case 0xd0:
                if immediate == 0 { guard uleb() else { return false } }
            default: return false
            }
        }
        return true
    }

    /// `@rpath/libswift….dylib` names any Mach-O in the app loads, that the app doesn't contain and that
    /// macOS has only in the Catalyst folder.
    static func missingSwiftLibraries(in app: URL) -> [String] {
        (try? plan(app: app, preventive: false).changes.libraries) ?? []
    }

    /// Libraries a thin 64-bit Mach-O can't start without, read from its header only. Weakly linked ones
    /// are left out: dyld already carries on when they're missing.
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
            // LC_LOAD_DYLIB, LC_REEXPORT_DYLIB, LC_LAZY_LOAD_DYLIB, LC_LOAD_UPWARD_DYLIB
            guard [0xc, 0x8000_001f, 0x20, 0x8000_0023].contains(kind) else { return }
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
        try forEachCommand(data.subdata(in: 32..<end), base: 32) { kind, start, commandSize in
            guard kind == 0x19 else { return } // LC_SEGMENT_64
            guard commandSize >= 72, let fileOffset = Int(exactly: qword(data, start + 40)) else {
                throw CatalystLibraryRepairError.unreadable
            }
            let fileSize = qword(data, start + 48)
            if fileOffset > 0, fileSize > 0 { firstData = min(firstData, fileOffset) }
            let sections = Int(word(data, start + 64))
            guard 72 + sections * 80 <= commandSize else { throw CatalystLibraryRepairError.unreadable }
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
    static func resign(_ app: URL, deep: Bool) throws {
        let environment = ProcessRunner.environment(home: FileManager.default.homeDirectoryForCurrentUser,
                                                    temporary: FileManager.default.temporaryDirectory)
        let codesign = URL(fileURLWithPath: "/usr/bin/codesign")
        let signed = try? ProcessRunner.run(codesign, arguments: [
            "--force", "--sign", "-", "--timestamp=none", "--preserve-metadata=entitlements,flags", app.path,
        ], environment: environment, timeout: .seconds(120))
        let verified = try? ProcessRunner.run(codesign, arguments: (deep ? ["--verify", "--deep", "--strict"] : ["--verify", "--strict"]) + [app.path],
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
        guard size >= 12 else { throw CatalystLibraryRepairError.unreadable }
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
