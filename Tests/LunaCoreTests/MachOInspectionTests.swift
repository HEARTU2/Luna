import Foundation
import LunaCore
import MachO
import Testing

@Test func reportsThinPlatformAndEncryptionDeclaration() throws {
    let ios = buildVersion(PLATFORM_IOS)
    let encrypted = thin([ios, encryptedRegion(id: 1)])
    let clear = thin([ios, encryptedRegion(id: 0)])
    let absent = thin([ios], subtype: 2)
    let encryptedInfo = try #require(inspect(encrypted).first)
    let clearInfo = try #require(inspect(clear).first)
    let absentInfo = try #require(inspect(absent).first)
    #expect(encryptedInfo.architecture == "arm64")
    #expect(encryptedInfo.platforms.first?.name == "iOS")
    #expect(encryptedInfo.platforms.first?.usesLegacyCommand == false)
    #expect(encryptedInfo.encryption == .declaredEncrypted)
    #expect(clearInfo.encryption == .declaredClear)
    #expect(absentInfo.architecture == "arm64e")
    #expect(absentInfo.encryption == .commandAbsent)
}

@Test func distinguishesLegacyDeploymentAndWatchArchitecture() throws {
    let legacy = words(UInt32(LC_VERSION_MIN_WATCHOS), 16, 0, 0)
    let watch = thin([legacy], cpu: UInt32(CPU_TYPE_ARM64_32), wide: false)
    let report = try #require(inspect(watch).first)
    #expect(report.architecture == "arm64_32")
    #expect(report.platforms.first?.name == "watchOS")
    #expect(report.platforms.first?.usesLegacyCommand == true)
}

@Test(arguments: [false, true])
func checksEachUniversalSliceWithIndependentPlatformAndEncryption(_ wideFAT: Bool) throws {
    let first = thin([buildVersion(PLATFORM_IOS), encryptedRegion(id: 1)])
    let second = thin([buildVersion(PLATFORM_IOSSIMULATOR)], subtype: 2)
    let reports = try inspect(universal(first, second, wide: wideFAT))
    #expect(reports.map(\.architecture) == ["arm64", "arm64e"])
    #expect(reports.flatMap(\.platforms).map(\.name) == ["iOS", "iOS Simulator"])
    #expect(reports.map(\.encryption) == [.declaredEncrypted, .commandAbsent])
}

@Test func rejectsInvalidCommandsAndLimitsBeforeReportingMetadata() throws {
    let ios = buildVersion(PLATFORM_IOS)
    let protected = encryptedRegion(id: 1)
    let cases = [
        thin([words(UInt32(LC_BUILD_VERSION), 0, 0, 0, 0, 0)]),
        thin([words(UInt32(LC_BUILD_VERSION), 24, UInt32(PLATFORM_IOS), 0, 0, 1)]),
        thin([ios, ios]),
        thin([ios, protected, protected]),
        thin([ios, encryptedRegion(id: 1, offset: 1)]),
        thin([ios, encryptedRegion(id: 1, offset: 200, length: 100)]),
        thin([ios, encryptedRegion(id: 1, length: 0)]),
        thin([ios, words(UInt32(LC_ENCRYPTION_INFO), 24, 128, 32, 1, 0)]),
        Data(thin([ios]).prefix(40)),
    ]
    for candidate in cases {
        #expect(throws: MachOInspectionError.malformed) { try inspect(candidate) }
    }
    var oversized = thin([ios])
    oversized.replaceSubrange(20..<24, with: words(1_048_577))
    #expect(throws: MachOInspectionError.metadataLimit) { try inspect(oversized) }
    #expect(throws: MachOInspectionError.unsupported) { try inspect(Data(repeating: 1, count: 42)) }
}

@Test func rejectsOverlappingMisalignedAndInconsistentUniversalSlices() throws {
    let first = thin([buildVersion(PLATFORM_IOS)])
    let second = thin([buildVersion(PLATFORM_IOSSIMULATOR)], subtype: 2)
    for offset: UInt32 in [128, 387, 768] {
        #expect(throws: MachOInspectionError.malformed) {
            try inspect(universal(first, second, secondOffset: offset))
        }
    }
    #expect(throws: MachOInspectionError.malformed) {
        try inspect(universal(first, first))
    }
    var tooMany = universal(first, second)
    tooMany.replaceSubrange(4..<8, with: bigEndianData(UInt32(17)))
    #expect(throws: MachOInspectionError.metadataLimit) { try inspect(tooMany) }
}

@Test func refusesSymlinkAndNonRegularFile() throws {
    try withTemporaryDirectory { folder in
        let target = folder.appendingPathComponent("binary")
        try thin([buildVersion(PLATFORM_IOS)]).write(to: target)
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(throws: MachOInspectionError.unreadable) { try MachOInspector.inspect(link) }
        #expect(throws: MachOInspectionError.unreadable) { try MachOInspector.inspect(folder) }
    }
}

private func inspect(_ bytes: Data) throws -> [MachOSliceInfo] {
    try withTemporaryDirectory { folder in
        let binary = folder.appendingPathComponent("fixture")
        try bytes.write(to: binary)
        return try MachOInspector.inspect(binary)
    }
}

private func withTemporaryDirectory<T>(_ run: (URL) throws -> T) throws -> T {
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try manager.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: folder) }
    return try run(folder)
}

private func buildVersion(_ platform: Int32) -> Data {
    words(UInt32(LC_BUILD_VERSION), 24, UInt32(platform), 0, 0, 0)
}

private func encryptedRegion(id: UInt32, offset: UInt32 = 128, length: UInt32 = 32) -> Data {
    words(UInt32(LC_ENCRYPTION_INFO_64), 24, offset, length, id, 0)
}

private func thin(_ commands: [Data], cpu: UInt32 = UInt32(CPU_TYPE_ARM64),
                  subtype: UInt32 = 0, wide: Bool = true) -> Data {
    let size = commands.reduce(0) { $0 + $1.count }
    var binary = words(wide ? MH_MAGIC_64 : MH_MAGIC, cpu, subtype, UInt32(MH_EXECUTE),
                       UInt32(commands.count), UInt32(size), 0)
    if wide { binary += words(0) }
    for command in commands { binary += command }
    binary += Data(repeating: 0, count: 256 - binary.count)
    return binary
}

private func universal(_ first: Data, _ second: Data, secondOffset: UInt32 = 384, wide: Bool = false) -> Data {
    var output = bigEndianData(wide ? FAT_MAGIC_64 : FAT_MAGIC)
    output += bigEndianData(UInt32(2))
    for (subtype, offset) in [(UInt32(0), UInt32(128)), (UInt32(2), secondOffset)] {
        output += bigEndianData(UInt32(CPU_TYPE_ARM64))
        output += bigEndianData(subtype)
        if wide {
            output += bigEndianData(UInt64(offset))
            output += bigEndianData(UInt64(256))
        } else {
            output += bigEndianData(offset)
            output += bigEndianData(UInt32(256))
        }
        output += bigEndianData(UInt32(7))
        if wide { output += bigEndianData(UInt32(0)) }
    }
    output += Data(repeating: 0, count: 128 - output.count)
    output += first
    output += second
    return output
}

private func words(_ values: UInt32...) -> Data {
    var bytes = Data()
    for value in values {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { bytes.append(contentsOf: $0) }
    }
    return bytes
}

private func bigEndianData<T: FixedWidthInteger>(_ value: T) -> Data {
    var big = value.bigEndian
    return withUnsafeBytes(of: &big) { Data($0) }
}
