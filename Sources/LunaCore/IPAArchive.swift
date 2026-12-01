import Darwin
import Foundation
import zlib

public enum IPAError: LocalizedError, Equatable {
    case unreadable, archive, limit, stagingStorage, inspectionStorage, path, extraField, integrity, layout, executable
    case signature, wrongApp, protectedApp, stagedPackageChanged
    case installerUnavailable, installerHandoff, recentHandoff
    case alreadyInstalled, installUnconfirmed, notNewer, updateTargetChanged

    public var errorDescription: String? {
        switch self {
        case .unreadable: "Choose a readable, regular IPA file."
        case .archive: "This ZIP layout is unsupported or inconsistent. Ask for a fresh download."
        case .limit: "The IPA is outside Luna’s inspection limits: 2 GiB packaged, 4 GiB unpacked, 1 GiB per file, 20,000 entries and bounded metadata."
        case .stagingStorage: "Luna couldn’t save a working copy in temporary storage. Check free disk space and try again."
        case .inspectionStorage: "Luna couldn’t write to temporary storage while validating the IPA. Check free disk space and try again."
        case .path: "The IPA contains a link, special file, or ambiguous path."
        case .extraField: "The IPA contains unsupported or malformed ZIP metadata."
        case .integrity: "A file inside the IPA failed its size or CRC check. Download it again."
        case .layout: "The IPA does not contain one complete iPhone or iPad app."
        case .executable: "The IPA contains missing or incompatible code. Apple silicon is required."
        case .signature: "The IPA is missing expected signing data. Download it again."
        case .wrongApp: "The package’s bundle identifier doesn’t match the selected app."
        case .protectedApp: "This app is protected, so Luna won’t replace or remove it. You can change that in the app’s info."
        case .stagedPackageChanged: "The working copy changed after validation. Try again so Luna can recheck it."
        case .installerUnavailable: "Apple’s iOS App Installer is unavailable on this Mac."
        case .installerHandoff: "macOS couldn’t open the package in Apple’s installer."
        case .recentHandoff: "Luna just started this app. Wait a moment, then try again."
        case .alreadyInstalled: "This app is already installed. Update it instead, or close this sheet."
        case .installUnconfirmed: "Luna couldn’t verify the installed copy. Refresh Installed Apps and check Applications."
        case .notNewer: "This package isn’t newer than the installed app. Download a later version."
        case .updateTargetChanged: "The installed app changed, moved or has more than one copy. Review Installed Apps and try again."
        }
    }
}

struct IPAArchive {
    static let fileLimit = 2 * 1024 * 1024 * 1024
    private static let expandedLimit = 4 * 1024 * 1024 * 1024
    private static let chunkSize = 64 * 1024

    struct Entry {
        let name: String
        let directory: Bool
        let size: Int
        let packed: Range<Int>
        let crc: UInt32
        let method: Int
    }

    let entries: [Entry]
    private let file: FileHandle

    init(_ url: URL) throws {
        guard url.isFileURL else { throw IPAError.unreadable }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw IPAError.unreadable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw IPAError.unreadable }
        guard info.st_size >= 22 else { throw IPAError.archive }
        guard info.st_size <= Self.fileLimit else { throw IPAError.limit }
        let length = Int(info.st_size)
        let tailSize = min(length, 22 + 65_535)
        let tail = try Self.read(file, at: length - tailSize, count: tailSize)
        let ends = stride(from: tailSize - 22, through: 0, by: -1).filter {
            tail.zip32($0) == 0x06054b50 && $0 + 22 + tail.zip16($0 + 20) == tailSize
        }
        guard ends.count == 1, let end = ends.first else { throw IPAError.archive }
        let count = tail.zip16(end + 10)
        let centralSize = tail.zip32(end + 12)
        let central = tail.zip32(end + 16)
        guard tail.zip32(end + 4) == 0, tail.zip16(end + 8) == count,
              count > 0, central + centralSize == length - tailSize + end else { throw IPAError.archive }
        guard count <= 20_000, centralSize <= 32 * 1024 * 1024 else { throw IPAError.limit }
        let table = try Self.read(file, at: central, count: centralSize)
        var cursor = 0
        var ranges: [Range<Int>] = []
        var paths = Paths()
        var expanded = 0
        var entries: [Entry] = []
        for _ in 0..<count {
            try Task.checkCancellation()
            guard cursor + 46 <= table.count, table.zip32(cursor) == 0x02014b50 else { throw IPAError.archive }
            let flags = table.zip16(cursor + 8)
            let method = table.zip16(cursor + 10)
            let crc = table.zip32(cursor + 16)
            let packed = table.zip32(cursor + 20)
            let size = table.zip32(cursor + 24)
            let nameSize = table.zip16(cursor + 28)
            let extraSize = table.zip16(cursor + 30)
            let commentSize = table.zip16(cursor + 32)
            let attributes = table.zip32(cursor + 38)
            let offset = table.zip32(cursor + 42)
            let start = cursor + 46
            let extraStart = start + nameSize
            let next = extraStart + extraSize + commentSize
            guard (1...1024).contains(nameSize), next <= table.count, table.zip16(cursor + 34) == 0,
                  flags & ~0x080e == 0, method == 0 || method == 8,
                  method != 0 || (flags & 6 == 0 && packed == size),
                  offset + 30 <= central, offset + 30 + nameSize <= central else { throw IPAError.archive }
            try Self.checkExtra(table, range: extraStart..<(extraStart + extraSize), local: false)
            let nameBytes = table.subdata(in: start..<extraStart)
            guard let name = String(data: nameBytes, encoding: .utf8),
                  flags & 0x0800 != 0 || nameBytes.allSatisfy({ $0 < 128 }) else { throw IPAError.path }
            let isDirectory = name.hasSuffix("/")
            let unix = attributes >> 16
            let type = unix & 0o170000
            guard type == 0 || type == (isDirectory ? 0o040000 : 0o100000),
                  unix & 0o7000 == 0, attributes & 0x08 == 0,
                  isDirectory ? size == 0 : attributes & 0x10 == 0 else { throw IPAError.path }
            let path = isDirectory ? String(name.dropLast()) : name
            try paths.insert(path, directory: isDirectory)
            expanded += size
            guard size <= 1024 * 1024 * 1024, expanded <= Self.expandedLimit else { throw IPAError.limit }

            let header = try Self.read(file, at: offset, count: 30)
            guard header.zip32(0) == 0x04034b50, header.zip16(6) == flags,
                  header.zip16(8) == method, header.zip16(26) == nameSize else { throw IPAError.archive }
            let localExtra = header.zip16(28)
            let dataStart = offset + 30 + nameSize + localExtra
            let dataEnd = dataStart + packed
            guard dataEnd <= central else { throw IPAError.archive }
            let local = try Self.read(file, at: offset + 30, count: nameSize + localExtra)
            guard local.prefix(nameSize).elementsEqual(nameBytes) else { throw IPAError.archive }
            try Self.checkExtra(local, range: nameSize..<local.count, local: true, unixMode: unix)
            let usesDescriptor = flags & 8 != 0
            for (field, expected) in [(14, crc), (18, packed), (22, size)] {
                let actual = header.zip32(field)
                guard actual == expected || (usesDescriptor && actual == 0) else { throw IPAError.archive }
            }
            var memberEnd = dataEnd
            if usesDescriptor {
                let descriptorSize = min(16, central - dataEnd)
                guard descriptorSize >= 12 else { throw IPAError.archive }
                let descriptor = try Self.read(file, at: dataEnd, count: descriptorSize)
                func matches(at index: Int) -> Bool {
                    descriptor.zip32(index) == crc && descriptor.zip32(index + 4) == packed &&
                        descriptor.zip32(index + 8) == size
                }
                let plain = matches(at: 0)
                let marked = descriptorSize == 16 && descriptor.zip32(0) == 0x08074b50 && matches(at: 4)
                guard plain != marked else { throw IPAError.archive }
                memberEnd += marked ? 16 : 12
            }
            ranges.append(offset..<memberEnd)
            entries.append(Entry(name: path, directory: isDirectory, size: size, packed: dataStart..<dataEnd,
                                 crc: UInt32(crc), method: method))
            cursor = next
        }

        var boundary = 0
        for region in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            guard region.lowerBound == boundary else { throw IPAError.archive }
            boundary = region.upperBound
        }
        guard cursor == centralSize, boundary == central else { throw IPAError.archive }
        try paths.validate()
        self.file = file
        self.entries = entries
    }

    private struct Paths {
        var names: [String: Bool] = [:]
        var parents: Set<String> = []
        var spellings: [String: String] = [:]
        var budget = 0

        mutating func insert(_ path: String, directory: Bool) throws {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard (1...32).contains(parts.count), !path.contains("\\"), !path.contains(":"),
                  path.rangeOfCharacter(from: .controlCharacters) == nil,
                  parts.allSatisfy({ !$0.isEmpty && !$0.hasSuffix(".") && !$0.hasSuffix(" ") }) else {
                throw IPAError.path
            }
            var prefix = ""
            for (index, part) in parts.enumerated() {
                prefix += (prefix.isEmpty ? "" : "/") + part
                let key = prefix.precomposedStringWithCanonicalMapping.folding(
                    options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX")
                )
                if let original = spellings[key] {
                    guard prefix.utf8.elementsEqual(original.utf8) else { throw IPAError.path }
                } else {
                    budget += prefix.utf8.count + key.utf8.count
                    guard budget <= 32 * 1024 * 1024 else { throw IPAError.limit }
                    spellings[key] = prefix
                }
                if index < parts.count - 1 {
                    parents.insert(key)
                } else {
                    guard names.updateValue(directory, forKey: key) == nil else { throw IPAError.path }
                }
            }
        }

        func validate() throws {
            guard !parents.contains(where: { names[$0] == false }) else { throw IPAError.path }
        }
    }

    private static func checkExtra(_ bytes: Data, range: Range<Int>, local: Bool, unixMode: Int? = nil) throws {
        var index = range.lowerBound
        var tags: Set<Int> = []
        while index < range.upperBound {
            guard index + 4 <= range.upperBound else { throw IPAError.extraField }
            let tag = bytes.zip16(index)
            let count = bytes.zip16(index + 2)
            index += 4
            guard tags.insert(tag).inserted, index + count <= range.upperBound else { throw IPAError.extraField }
            switch tag {
            case 0x5855:
                // Old Info-ZIP Unix timestamps. The local form can also carry 16-bit UID/GID.
                guard count == 8 || (local && count == 12) else { throw IPAError.extraField }
            case 0x5a53:
                // Apple's local ZIP mode field is accepted only when it repeats the validated central mode.
                guard local, count == 2, bytes.zip16(index) == unixMode else { throw IPAError.extraField }
            case 0x5455:
                guard count >= 1 else { throw IPAError.extraField }
                let flags = bytes[index]
                let fields = (local ? flags & 7 : flags & 1).nonzeroBitCount
                guard flags & ~7 == 0, count == 1 + 4 * fields else { throw IPAError.extraField }
            case 0x7875:
                guard count >= 5, bytes[index] == 1 else { throw IPAError.extraField }
                let uid = Int(bytes[index + 1])
                guard (1...4).contains(uid), 2 + uid < count else { throw IPAError.extraField }
                let gid = Int(bytes[index + 2 + uid])
                guard (1...4).contains(gid), count == 3 + uid + gid else { throw IPAError.extraField }
            default:
                throw IPAError.extraField
            }
            index += count
        }
        guard !tags.contains(0x5855) || tags.isDisjoint(with: [0x5455, 0x7875]) else { throw IPAError.extraField }
    }

    func stream(_ entry: Entry, consume: (UnsafeBufferPointer<UInt8>) throws -> Void) throws {
        var length = 0
        var crc = uLong(0)
        func check(_ chunk: UnsafeBufferPointer<UInt8>) throws {
            length += chunk.count
            guard length <= entry.size else { throw IPAError.integrity }
            crc = crc32(crc, chunk.baseAddress, uInt(chunk.count))
            try consume(chunk)
        }
        var offset = entry.packed.lowerBound
        if entry.method == 0 {
            while offset < entry.packed.upperBound {
                try Task.checkCancellation()
                let data = try Self.read(file, at: offset, count: min(Self.chunkSize, entry.packed.upperBound - offset))
                try data.withUnsafeBytes { try check($0.bindMemory(to: UInt8.self)) }
                offset += data.count
            }
        } else {
            var decoder = z_stream()
            guard inflateInit2_(&decoder, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw IPAError.integrity
            }
            defer { inflateEnd(&decoder) }
            var output = [UInt8](repeating: 0, count: Self.chunkSize)
            var ended = false
            while offset < entry.packed.upperBound && !ended {
                try Task.checkCancellation()
                let data = try Self.read(file, at: offset, count: min(Self.chunkSize, entry.packed.upperBound - offset))
                offset += data.count
                try data.withUnsafeBytes { input in
                    decoder.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
                    decoder.avail_in = uInt(input.count)
                    repeat {
                        try Task.checkCancellation()
                        let status = try output.withUnsafeMutableBufferPointer { buffer in
                            decoder.next_out = buffer.baseAddress
                            decoder.avail_out = uInt(buffer.count)
                            let result = inflate(&decoder, Z_NO_FLUSH)
                            let used = buffer.count - Int(decoder.avail_out)
                            if used > 0 { try check(UnsafeBufferPointer(start: buffer.baseAddress, count: used)) }
                            return result
                        }
                        if status == Z_STREAM_END {
                            guard decoder.avail_in == 0, offset == entry.packed.upperBound else {
                                throw IPAError.integrity
                            }
                            ended = true
                            break
                        }
                        if status == Z_BUF_ERROR, decoder.avail_in == 0 { break }
                        guard status == Z_OK else { throw IPAError.integrity }
                    } while decoder.avail_in > 0 || decoder.avail_out == 0
                }
            }
            guard ended else { throw IPAError.integrity }
        }
        guard length == entry.size, crc == uLong(entry.crc) else { throw IPAError.integrity }
    }

    private static func read(_ file: FileHandle, at offset: Int, count: Int) throws -> Data {
        if count == 0 { return Data() }
        do {
            try file.seek(toOffset: UInt64(offset))
            guard let data = try file.read(upToCount: count), data.count == count else { throw IPAError.archive }
            return data
        } catch {
            throw IPAError.archive
        }
    }
}

extension Data {
    fileprivate func zip16(_ offset: Int) -> Int {
        withUnsafeBytes { Int(UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self))) }
    }

    fileprivate func zip32(_ offset: Int) -> Int {
        withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
    }
}
