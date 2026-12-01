import Darwin
import Foundation
import MachO

public enum MachOInspectionError: LocalizedError, Equatable {
    case unreadable, unsupported, malformed, metadataLimit

    public var errorDescription: String? {
        switch self {
        case .unreadable: "Couldn’t read the regular executable file."
        case .unsupported: "This executable format is outside Luna’s Mach-O inspection support."
        case .malformed: "The Mach-O headers or inspected load commands are inconsistent or truncated."
        case .metadataLimit: "The Mach-O metadata exceeds Luna’s inspection limits."
        }
    }
}

public struct MachOSliceInfo: Equatable, Sendable {
    public enum Encryption: String, Sendable {
        case commandAbsent = "command-absent"
        case declaredClear = "declared-clear"
        case declaredEncrypted = "declared-encrypted"
    }

    public struct Platform: Equatable, Sendable {
        public let id: Int32
        public let usesLegacyCommand: Bool

        public var name: String {
            switch id {
            case PLATFORM_MACOS: "macOS"
            case PLATFORM_IOS: "iOS"
            case PLATFORM_TVOS: "tvOS"
            case PLATFORM_WATCHOS: "watchOS"
            case PLATFORM_MACCATALYST: "Mac Catalyst"
            case PLATFORM_IOSSIMULATOR: "iOS Simulator"
            case PLATFORM_TVOSSIMULATOR: "tvOS Simulator"
            case PLATFORM_WATCHOSSIMULATOR: "watchOS Simulator"
            default: "platform-\(id)"
            }
        }
    }

    public let cpuType: UInt32
    public let cpuSubtype: UInt32
    public let platforms: [Platform]
    public let encryption: Encryption
    public let fileType: Int32
    public let hasSignature: Bool

    public var architecture: String {
        switch Int32(bitPattern: cpuType) {
        case CPU_TYPE_ARM64: cpuSubtype & 0x00ff_ffff == 2 ? "arm64e" : "arm64"
        case CPU_TYPE_ARM64_32: "arm64_32"
        case CPU_TYPE_X86_64: "x86_64"
        case CPU_TYPE_ARM: "arm"
        default: "cpu-\(cpuType)"
        }
    }
}

public enum MachOInspector {
    private static let maxSlices = 16
    private static let maxCommandBytes = 1024 * 1024

    public static func inspect(_ url: URL) throws -> [MachOSliceInfo] {
        guard url.isFileURL else { throw MachOInspectionError.unreadable }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw MachOInspectionError.unreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG, metadata.st_size >= 0 else {
            throw MachOInspectionError.unreadable
        }
        return try inspect(handle, length: UInt64(metadata.st_size))
    }

    static func inspect(_ handle: FileHandle, length: UInt64) throws -> [MachOSliceInfo] {
        try inspect(length: length) { offset, count in
            try read(handle, offset: offset, count: count)
        }
    }

    static func hasMagic(_ bytes: Data) -> Bool {
        guard bytes.count >= 4 else { return false }
        let magic = word(bytes, at: 0)
        let universal = word(bytes, at: 0, bigEndian: true)
        return [MH_MAGIC, MH_MAGIC_64, MH_CIGAM, MH_CIGAM_64].contains(magic) ||
            [FAT_MAGIC, FAT_MAGIC_64, FAT_CIGAM, FAT_CIGAM_64].contains(universal)
    }

    private typealias Reader = (UInt64, Int) throws -> Data

    private static func inspect(length: UInt64, read: Reader) throws -> [MachOSliceInfo] {
        guard length >= 4 else { throw MachOInspectionError.malformed }
        let magic = try read(0, 4)
        switch word(magic, at: 0, bigEndian: true) {
        case FAT_MAGIC:
            return try inspectUniversal(length: length, wide: false, read: read)
        case FAT_MAGIC_64:
            return try inspectUniversal(length: length, wide: true, read: read)
        default:
            return [try inspectSlice(region: 0..<length, expectedCPU: nil, read: read)]
        }
    }

    private struct CPU {
        let type: UInt32
        let subtype: UInt32
    }

    private static func inspectUniversal(length: UInt64, wide: Bool, read: Reader) throws -> [MachOSliceInfo] {
        let headerSize = MemoryLayout<fat_header>.size
        let rowSize = wide ? MemoryLayout<fat_arch_64>.size : MemoryLayout<fat_arch>.size
        guard length >= headerSize else { throw MachOInspectionError.malformed }
        let header = try read(0, headerSize)
        let count = Int(word(header, at: 4, bigEndian: true))
        guard count > 0 else { throw MachOInspectionError.malformed }
        guard count <= maxSlices else { throw MachOInspectionError.metadataLimit }
        let payloadStart = UInt64(headerSize + count * rowSize)
        guard payloadStart <= length else { throw MachOInspectionError.malformed }
        let table = try read(UInt64(headerSize), count * rowSize)
        var regions: [Range<UInt64>] = []
        var results: [MachOSliceInfo] = []
        for row in stride(from: 0, to: table.count, by: rowSize) {
            let cpu = CPU(type: word(table, at: row, bigEndian: true),
                          subtype: word(table, at: row + 4, bigEndian: true))
            let start = fatOffset(table, at: row + 8, wide: wide)
            let size = fatOffset(table, at: row + (wide ? 16 : 12), wide: wide)
            let alignment = word(table, at: row + (wide ? 24 : 16), bigEndian: true)
            guard !wide || word(table, at: row + 28, bigEndian: true) == 0,
                  alignment <= 31, start % (UInt64(1) << alignment) == 0,
                  start >= payloadStart, start < length, size > 0, size <= length - start else {
                throw MachOInspectionError.malformed
            }
            let region = start..<(start + size)
            guard !regions.contains(where: { $0.overlaps(region) }),
                  !results.contains(where: { $0.cpuType == cpu.type && $0.cpuSubtype == cpu.subtype }) else {
                throw MachOInspectionError.malformed
            }
            regions.append(region)
            results.append(try inspectSlice(region: region, expectedCPU: cpu, read: read))
        }
        return results
    }

    private static func inspectSlice(region: Range<UInt64>, expectedCPU: CPU?, read: Reader) throws -> MachOSliceInfo {
        let length = region.upperBound - region.lowerBound
        guard length >= MemoryLayout<mach_header>.size else { throw MachOInspectionError.malformed }
        let header = try read(region.lowerBound, MemoryLayout<mach_header>.size)
        let magic = word(header, at: 0)
        guard magic == MH_MAGIC || magic == MH_MAGIC_64 else { throw MachOInspectionError.unsupported }
        let wide = magic == MH_MAGIC_64
        let headerSize = wide ? MemoryLayout<mach_header_64>.size : MemoryLayout<mach_header>.size
        let cpu = CPU(type: word(header, at: 4), subtype: word(header, at: 8))
        let fileType = Int32(bitPattern: word(header, at: 12))
        guard [MH_EXECUTE, MH_DYLIB, MH_BUNDLE].contains(fileType) else { throw MachOInspectionError.unsupported }
        if let expectedCPU, expectedCPU.type != cpu.type || expectedCPU.subtype != cpu.subtype {
            throw MachOInspectionError.malformed
        }
        let commandCount = Int(word(header, at: 16))
        let commandBytes = Int(word(header, at: 20))
        guard commandBytes <= maxCommandBytes else { throw MachOInspectionError.metadataLimit }
        let commandEnd = UInt64(headerSize + commandBytes)
        guard commandCount > 0, commandCount <= commandBytes / 8, commandEnd <= length else {
            throw MachOInspectionError.malformed
        }
        let commands = try read(region.lowerBound + UInt64(headerSize), commandBytes)
        var cursor = 0
        var hasSignature = false
        var encryption: MachOSliceInfo.Encryption?
        var platforms: [MachOSliceInfo.Platform] = []
        for _ in 0..<commandCount {
            guard commands.count - cursor >= 8 else { throw MachOInspectionError.malformed }
            let kind = Int32(bitPattern: word(commands, at: cursor))
            let size = Int(word(commands, at: cursor + 4))
            guard size >= 8, size <= commands.count - cursor, size.isMultiple(of: wide ? 8 : 4) else {
                throw MachOInspectionError.malformed
            }
            switch kind {
            case LC_CODE_SIGNATURE:
                guard size == 16, !hasSignature else { throw MachOInspectionError.malformed }
                let start = UInt64(word(commands, at: cursor + 8))
                let count = UInt64(word(commands, at: cursor + 12))
                guard start >= commandEnd, start <= length, count >= 20, count <= length - start else {
                    throw MachOInspectionError.malformed
                }
                let signature = try read(region.lowerBound + start, 12)
                let blobLength = UInt64(word(signature, at: 4, bigEndian: true))
                let indexCount = UInt64(word(signature, at: 8, bigEndian: true))
                guard word(signature, at: 0, bigEndian: true) == 0xfade0cc0,
                      blobLength >= 20, blobLength <= count, (1...1024).contains(indexCount),
                      indexCount <= (blobLength - 12) / 8 else { throw MachOInspectionError.malformed }
                hasSignature = true
            case LC_ENCRYPTION_INFO, LC_ENCRYPTION_INFO_64:
                guard encryption == nil else { throw MachOInspectionError.malformed }
                encryption = try encryptionStatus(in: commands, at: cursor, kind: kind, size: size,
                                                  wide: wide, commandEnd: commandEnd, length: length)
            case LC_BUILD_VERSION:
                guard size >= 24, Int(word(commands, at: cursor + 20)) == (size - 24) / 8,
                      (size - 24).isMultiple(of: 8) else { throw MachOInspectionError.malformed }
                let id = Int32(bitPattern: word(commands, at: cursor + 8))
                guard id > 0 else { throw MachOInspectionError.malformed }
                platforms.append(.init(id: id, usesLegacyCommand: false))
            case LC_VERSION_MIN_MACOSX, LC_VERSION_MIN_IPHONEOS, LC_VERSION_MIN_TVOS, LC_VERSION_MIN_WATCHOS:
                guard size == 16, let id = legacyPlatforms[kind] else { throw MachOInspectionError.malformed }
                platforms.append(.init(id: id, usesLegacyCommand: true))
            default:
                break
            }
            cursor += size
        }
        guard cursor == commands.count, platforms.count == Set(platforms.map(\.id)).count else {
            throw MachOInspectionError.malformed
        }
        return MachOSliceInfo(cpuType: cpu.type, cpuSubtype: cpu.subtype,
                             platforms: platforms, encryption: encryption ?? .commandAbsent,
                             fileType: fileType, hasSignature: hasSignature)
    }

    private static let legacyPlatforms = [
        LC_VERSION_MIN_MACOSX: PLATFORM_MACOS, LC_VERSION_MIN_IPHONEOS: PLATFORM_IOS,
        LC_VERSION_MIN_TVOS: PLATFORM_TVOS, LC_VERSION_MIN_WATCHOS: PLATFORM_WATCHOS,
    ]

    private static func encryptionStatus(in data: Data, at cursor: Int, kind: Int32, size: Int,
                                         wide: Bool, commandEnd: UInt64, length: UInt64) throws -> MachOSliceInfo.Encryption {
        let expectedKind = wide ? LC_ENCRYPTION_INFO_64 : LC_ENCRYPTION_INFO
        let expectedSize = wide ? MemoryLayout<encryption_info_command_64>.size : MemoryLayout<encryption_info_command>.size
        guard kind == expectedKind, size == expectedSize else { throw MachOInspectionError.malformed }
        let offset = UInt64(word(data, at: cursor + 8))
        let count = UInt64(word(data, at: cursor + 12))
        let identifier = word(data, at: cursor + 16)
        guard offset <= length, count <= length - offset,
              count == 0 ? identifier == 0 : offset >= commandEnd else { throw MachOInspectionError.malformed }
        return identifier == 0 ? .declaredClear : .declaredEncrypted
    }

    private static func read(_ handle: FileHandle, offset: UInt64, count: Int) throws -> Data {
        do {
            try handle.seek(toOffset: offset)
            guard let data = try handle.read(upToCount: count), data.count == count else {
                throw MachOInspectionError.malformed
            }
            return data
        } catch let error as MachOInspectionError {
            throw error
        } catch {
            throw MachOInspectionError.unreadable
        }
    }

    private static func word(_ bytes: Data, at offset: Int, bigEndian: Bool = false) -> UInt32 {
        // Header and command bounds are checked before each field access.
        let value = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
        return bigEndian ? UInt32(bigEndian: value) : UInt32(littleEndian: value)
    }

    private static func fatOffset(_ bytes: Data, at offset: Int, wide: Bool) -> UInt64 {
        if wide {
            return bytes.withUnsafeBytes { UInt64(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
        }
        return UInt64(word(bytes, at: offset, bigEndian: true))
    }
}
