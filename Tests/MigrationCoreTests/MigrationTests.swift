import Foundation
import Testing
@testable import MigrationCore

private func fixture(_ body: (URL) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data().write(to: dir.appendingPathComponent("Debian 12.vmdk"))
    try body(dir)
}
private let base = """
guestOS = "debian12-64"
memsize = "4096"
numvcpus = "4"
scsi0.present = "TRUE"
scsi0:0.present = "TRUE"
scsi0:0.fileName = "Debian 12.vmdk"
"""
@Test func parserCaseAndEscapes() throws {
    let s = try VMware.parse("  DisplayName = \"Debian |22test|22\"\n# ignored\nmemsize = 4096")
    #expect(s["displayname"] == "Debian \"test\"")
    #expect(s["memsize"] == "4096")
}
@Test func conflictingKeys() { #expect(throws: MigrationError.self) { try VMware.parse("RAM=1\nram=2") } }
@Test func missingFirmwareRegression() throws {
    try fixture { dir in
        let p = try VMware.makePlan(VMware.parse(base), vmx: dir.appendingPathComponent("cp19.vmx"))
        #expect(p.firmware == .bios); #expect(p.memory == 4096); #expect(p.cores == 4); #expect(p.disks.count == 1); #expect(p.disks[0].interface == .ide)
        #expect(p.warnings.contains { $0.contains("legacy BIOS") })
    }
}
@Test func explicitEFIAndOverrides() throws {
    try fixture { dir in
        let p = try VMware.makePlan(VMware.parse(base + "\nfirmware = \"efi\""), vmx: dir.appendingPathComponent("cp19.vmx"), overrides: .init(memory: 2048, diskInterface: .virtio))
        #expect(p.firmware == .efi); #expect(p.memory == 2048); #expect(p.disks[0].interface == .virtio)
    }
}
@Test func snapshotRefused() throws { try fixture { dir in #expect(throws: MigrationError.self) { try VMware.makePlan(VMware.parse(base.replacingOccurrences(of: "Debian 12.vmdk", with: "Debian 12-000001.vmdk")), vmx: dir.appendingPathComponent("test.vmx")) } } }
@Test func inactiveDiskRefused() throws { try fixture { dir in #expect(throws: MigrationError.self) { try VMware.makePlan(VMware.parse(base.replacingOccurrences(of: "scsi0:0.present = \"TRUE\"", with: "scsi0:0.present = \"FALSE\"")), vmx: dir.appendingPathComponent("test.vmx")) } } }
@Test func pathEscapeRefused() throws { try fixture { dir in #expect(throws: MigrationError.self) { try VMware.makePlan(VMware.parse(base.replacingOccurrences(of: "Debian 12.vmdk", with: "../other.vmdk")), vmx: dir.appendingPathComponent("test.vmx")) } } }
@Test func lockedSourceRefused() throws { try fixture { dir in try FileManager.default.createDirectory(at: dir.appendingPathComponent("test.vmx.lck"), withIntermediateDirectories: false); #expect(throws: MigrationError.self) { try VMware.checkOffline(dir) } } }
@Test func unsafeGuestRefused() throws { try fixture { dir in #expect(throws: MigrationError.self) { try VMware.makePlan(VMware.parse(base.replacingOccurrences(of: "debian12-64", with: "windows9-64")), vmx: dir.appendingPathComponent("test.vmx")) } } }
@Test func multipleDisks() throws { try fixture { dir in try Data().write(to: dir.appendingPathComponent("second.vmdk")); let p = try VMware.makePlan(VMware.parse(base + "\nscsi0:1.fileName = \"second.vmdk\""), vmx: dir.appendingPathComponent("test.vmx")); #expect(p.disks.map(\.slot) == ["scsi0:0", "scsi0:1"]) } }
@Test func argvDoesNotInterpolate() throws { try fixture { dir in let p = try VMware.makePlan(VMware.parse(base), vmx: dir.appendingPathComponent("test.vmx"), overrides: .init(name: "quoted \"name\"")); let d = PreparedDisk(slot: "scsi0:0", path: "/tmp/file with spaces.qcow2", interface: .ide, virtualSize: 1_048_576); #expect(UTM.arguments(p, [d], network: false) == ["quoted \"name\"", "4096", "4", "bios", "none", "/tmp/file with spaces.qcow2", "ide"]) } }
@Test func commandCapture() throws { let echo = try #require(ProcessRunner.find("echo")); let result = try ProcessRunner.run(echo, ["literal $(not a command)"]); #expect(result.stdout == "literal $(not a command)\n") }
@Test func qemuInfoDecode() throws { let info = try JSONDecoder().decode(ImageInfo.self, from: Data(#"{"format":"vmdk","virtual-size":17179869184,"actual-size":3000000000}"#.utf8)); #expect(info.virtualSize == 17179869184); #expect(info.backingFilename == nil) }

@Test func supportedUTMVersion() throws {
    try UTM.requireSupportedVersion("5.0.9-2")
    try UTM.requireSupportedVersion("5.1.0")
    #expect(throws: MigrationError.self) { try UTM.requireSupportedVersion("5.0.8") }
}

private func fakeQEMU(_ dir: URL, mismatch: Bool = false, badCompare: Bool = false) throws -> QEMU {
    let tool = dir.appendingPathComponent("fake-qemu-img")
    let script = """
    #!/bin/sh
    case "$1" in
      info)
        if [ "$4" = "vmdk" ]; then
          printf '%s\\n' '{"format":"vmdk","virtual-size":1048576}'
        else
          printf '%s\\n' '{"format":"qcow2","virtual-size":\(mismatch ? 524288 : 1048576)}'
        fi ;;
      convert) for arg do target=$arg; done; printf 'fixture' > "$target" ;;
      check) exit 0 ;;
      compare) exit \(badCompare ? 1 : 0) ;;
      *) exit 2 ;;
    esac
    """
    try script.write(to: tool, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
    return QEMU(executable: tool)
}
@Test func conversionPipelineMock() throws {
    try fixture { dir in
        let q = try fakeQEMU(dir)
        let p = try VMware.makePlan(VMware.parse(base), vmx: dir.appendingPathComponent("test.vmx"))
        let d = p.disks[0]
        let output = dir.appendingPathComponent("out.qcow2")
        let info = try q.sourceInfo(d)
        let result = try q.convert(d, expected: info, into: output)
        #expect(result.virtualSize == 1048576)
        #expect(throws: MigrationError.self) { try q.convert(d, expected: info, into: output) }
        #expect(throws: MigrationError.self) { try q.verifyAttached(result, path: output.path) }
        let imported = dir.appendingPathComponent("attached.qcow2")
        try FileManager.default.copyItem(at: output, to: imported)
        try q.verifyAttached(result, path: imported.path)
    }
}
@Test func capacityMismatchRejectedMock() throws {
    try fixture { dir in
        let q = try fakeQEMU(dir, mismatch: true)
        let p = try VMware.makePlan(VMware.parse(base), vmx: dir.appendingPathComponent("test.vmx"))
        let info = try q.sourceInfo(p.disks[0])
        #expect(throws: MigrationError.self) { try q.convert(p.disks[0], expected: info, into: dir.appendingPathComponent("out.qcow2")) }
    }
}
@Test func compareFailureRejectedMock() throws {
    try fixture { dir in
        let q = try fakeQEMU(dir, badCompare: true)
        let p = try VMware.makePlan(VMware.parse(base), vmx: dir.appendingPathComponent("test.vmx"))
        let info = try q.sourceInfo(p.disks[0])
        #expect(throws: MigrationError.self) { try q.convert(p.disks[0], expected: info, into: dir.appendingPathComponent("out.qcow2")) }
    }
}
