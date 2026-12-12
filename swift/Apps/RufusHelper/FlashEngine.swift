#if os(macOS)
import Foundation
import RufusCore

/// Privileged write pipeline — mirrors `rufus_worker.py` + `rufus.py` engine.
///
/// Stages: mount → format/bootsectors or dd write → copy → wim split → eject.
final class FlashEngine {
    private let emit: (ProgressEvent) -> Void
    private let fileManager = FileManager.default

    init(emit: @escaping (ProgressEvent) -> Void) {
        self.emit = emit
    }

    func run(_ request: FlashRequest) throws {
        let start = Date()
        let disk = try DiskValidator.validatedLiveDisk(
            matching: request.disk,
            imageSize: request.imageSize
        )

        let imageURL = URL(fileURLWithPath: request.imagePath)
        guard fileManager.fileExists(atPath: imageURL.path) else {
            throw FlashEngineError.io("Image not found: \(request.imagePath)")
        }

        if let linux = request.linux {
            try flashLinux(imageURL: imageURL, disk: disk, opts: linux)
        } else {
            try flashWindows(imageURL: imageURL, disk: disk, wimlibAvailable: request.wimlibAvailable)
        }

        emit(ProgressEvent(
            stage: .complete,
            elapsed: Date().timeIntervalSince(start)
        ))
    }

    // MARK: - Linux / raw

    private func flashLinux(imageURL: URL, disk: DiskIdentity, opts: LinuxWriteOptions) throws {
        if opts.mode == .dd {
            emit(.start(.write))
            try ddWrite(imageURL: imageURL, disk: disk, verify: opts.verify)
            emit(.done(.write))
            if opts.verify {
                emit(.done(.verify))
            }
            emit(ProgressEvent(stage: .eject, status: "done", bootNote: "Live USB — UEFI + Legacy BIOS"))
            return
        }

        emit(.start(.mount))
        let mounted = try attachISO(imageURL)
        defer { try? detach(mounted.device) }
        emit(.done(.mount))

        emit(.start(.copyFiles))
        try linuxFileCopy(mountPoint: mounted.mountPoint, disk: disk, opts: opts)
        emit(.done(.copyFiles))
        emit(ProgressEvent(stage: .eject, status: "done", bootNote: "File-copy mode — UEFI boot only"))
    }

    private func ddWrite(imageURL: URL, disk: DiskIdentity, verify: Bool) throws {
        _ = try DiskValidator.run(
            ["/usr/sbin/diskutil", "unmountDisk", "force", disk.deviceNode],
            check: false
        )
        let raw = disk.rawDeviceNode
        let total = try fileSize(imageURL)
        let chunkSize = RufusConstants.ddChunkSize

        let src = try FileHandle(forReadingFrom: imageURL)
        defer { try? src.close() }
        guard let dst = FileHandle(forUpdatingAtPath: raw) else {
            throw FlashEngineError.io("Cannot open \(raw) for writing")
        }
        defer { try? dst.close() }

        var done: UInt64 = 0
        while true {
            var chunk = try src.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            let pad = chunk.count % 512
            if pad != 0 {
                chunk.append(Data(count: 512 - pad))
            }
            try dst.write(contentsOf: chunk)
            done = min(done + UInt64(chunk.count), total)
            emit(ProgressEvent(stage: .write, status: "progress", done: done, total: total))
        }
        try dst.synchronize()

        if verify {
            try src.seek(toOffset: 0)
            try dst.seek(toOffset: 0)
            var vdone: UInt64 = 0
            while true {
                let want = try src.read(upToCount: chunkSize) ?? Data()
                if want.isEmpty { break }
                var got = try dst.read(upToCount: want.count + (want.count % 512 == 0 ? 0 : 512 - want.count % 512)) ?? Data()
                if got.count > want.count {
                    got = Data(got.prefix(want.count))
                }
                if got != want {
                    throw FlashEngineError.io("Verification failed near byte \(vdone) — the drive may be faulty.")
                }
                vdone += UInt64(want.count)
                emit(ProgressEvent(stage: .verify, status: "progress", done: vdone, total: total))
            }
        }

        _ = try DiskValidator.run(
            ["/usr/sbin/diskutil", "unmountDisk", "force", disk.deviceNode],
            check: false
        )
    }

    private func linuxFileCopy(mountPoint: String, disk: DiskIdentity, opts: LinuxWriteOptions) throws {
        let fmt = opts.scheme == .mbr ? "MBRFormat" : "GPTFormat"
        let label = ImageValidation.fatLabel(opts.label)
        _ = try DiskValidator.run(["/usr/sbin/diskutil", "unmountDisk", disk.deviceNode], check: false)
        _ = try DiskValidator.run([
            "/usr/sbin/diskutil", "eraseDisk", "FAT32", label, fmt, disk.deviceNode,
        ])
        let part = disk.deviceNode + (opts.scheme == .mbr ? "s1" : "s2")
        _ = try DiskValidator.run(["/usr/sbin/diskutil", "mount", part], check: false)
        let info = try DiskValidator.run(["/usr/sbin/diskutil", "info", "-plist", part])
        let dict = try DiskPlistParser.parseDictionary(info)
        guard let mp = dict["MountPoint"] as? String, !mp.isEmpty else {
            throw FlashEngineError.io("No mount point for \(part)")
        }
        try assertNoOversizedFiles(in: mountPoint)
        try copyTree(from: mountPoint, to: mp, skippingWim: false)
        _ = try DiskValidator.run(["/usr/sbin/diskutil", "unmountDisk", disk.deviceNode], check: false)
    }

    // MARK: - Windows

    private func flashWindows(imageURL: URL, disk: DiskIdentity, wimlibAvailable: Bool) throws {
        emit(.start(.mount))
        let mounted = try attachISO(imageURL)
        defer { try? detach(mounted.device) }

        let exists: (String) -> Bool = { rel in
            self.caseInsensitiveExists(root: mounted.mountPoint, relative: rel)
        }
        let isoInfo = ImageValidation.detectWindowsISO(pathExists: exists)
        let wimPath = findWim(in: mounted.mountPoint)
        if let wimPath, FAT32.wimRequiresSplit(try fileSize(wimPath)) {
            guard wimlibAvailable || WimlibLocator.findBinary() != nil else {
                throw FlashEngineError.missingWimlib
            }
        }
        emit(ProgressEvent(stage: .mount, status: "done", uefi: isoInfo.uefi))

        emit(.start(.format))
        _ = try DiskValidator.run(["/usr/sbin/diskutil", "unmountDisk", disk.deviceNode], check: false)
        _ = try DiskValidator.run([
            "/usr/sbin/diskutil", "eraseDisk", "FAT32",
            RufusConstants.windowsVolumeLabel, "MBRFormat", disk.deviceNode,
        ])
        emit(.done(.format))

        emit(.start(.bootsectors))
        if isoInfo.hasBootsect {
            try setMBRActivePartition(disk: disk)
        }
        try writeWindowsVBR(disk: disk, isoMount: mounted.mountPoint)
        emit(.done(.bootsectors))

        _ = try DiskValidator.run(["/usr/sbin/diskutil", "mount", disk.deviceNode + "s1"], check: false)
        let volInfo = try DiskValidator.run(["/usr/sbin/diskutil", "info", "-plist", disk.deviceNode + "s1"])
        let volDict = try DiskPlistParser.parseDictionary(volInfo)
        guard let usbVolume = volDict["MountPoint"] as? String, !usbVolume.isEmpty else {
            throw FlashEngineError.io("No mount point for \(disk.deviceNode)s1")
        }

        emit(.start(.copyFiles))
        try copyTree(from: mounted.mountPoint, to: usbVolume, skippingWim: true)
        emit(.done(.copyFiles))

        if let wimPath {
            let size = try fileSize(wimPath)
            if FAT32.wimRequiresSplit(size) {
                emit(ProgressEvent(stage: .copyWim, status: "start", split: true))
                try splitAndCopyWim(wimPath: wimPath, destinationRoot: usbVolume)
                emit(ProgressEvent(stage: .copyWim, status: "done", split: true))
            } else {
                emit(ProgressEvent(stage: .copyWim, status: "start", total: size, split: false))
                try copyWimDirect(wimPath: wimPath, destinationRoot: usbVolume)
                emit(ProgressEvent(stage: .copyWim, status: "done", split: false))
            }
        } else {
            emit(ProgressEvent(stage: .copyWim, status: "skipped"))
        }

        emit(.start(.eject))
        _ = try DiskValidator.run(["/usr/sbin/diskutil", "unmountDisk", disk.deviceNode], check: false)
        emit(.done(.eject))
    }

    // MARK: - Boot sectors

    private func setMBRActivePartition(disk: DiskIdentity) throws {
        _ = try DiskValidator.run(
            ["/usr/sbin/diskutil", "unmountDisk", "force", disk.deviceNode],
            check: false
        )
        let raw = disk.rawDeviceNode
        guard let fh = FileHandle(forUpdatingAtPath: raw) else {
            throw FlashEngineError.io("Cannot open \(raw)")
        }
        defer { try? fh.close() }
        var mbr = try fh.read(upToCount: 512) ?? Data()
        guard mbr.count == 512 else { throw FlashEngineError.io("Short MBR read") }
        for (i, off) in [446, 462, 478, 494].enumerated() {
            mbr[off] = (i == 0) ? 0x80 : 0x00
        }
        try fh.seek(toOffset: 0)
        try fh.write(contentsOf: mbr)
    }

    private func writeWindowsVBR(disk: DiskIdentity, isoMount: String) throws {
        let bootsect = URL(fileURLWithPath: isoMount)
            .appendingPathComponent("boot", isDirectory: true)
            .appendingPathComponent("bootsect.dat")
        guard fileManager.fileExists(atPath: bootsect.path) else { return }

        let partition = disk.deviceNode + "s1"
        let rawPart = partition.replacingOccurrences(of: "/dev/disk", with: "/dev/rdisk")
        _ = try DiskValidator.run(["/usr/sbin/diskutil", "unmount", partition], check: false)

        let newVBR = try Data(contentsOf: bootsect)
        guard newVBR.count >= 512 else { throw FlashEngineError.io("bootsect.dat too short") }

        guard let fh = FileHandle(forUpdatingAtPath: rawPart) else {
            throw FlashEngineError.io("Cannot open \(rawPart)")
        }
        defer { try? fh.close() }
        let current = try fh.read(upToCount: 512) ?? Data()
        guard current.count == 512 else { throw FlashEngineError.io("Short VBR read") }

        var merged = Data(count: 512)
        merged.replaceSubrange(0..<3, with: newVBR[0..<3])
        merged.replaceSubrange(3..<90, with: current[3..<90])
        merged.replaceSubrange(90..<512, with: newVBR[90..<512])
        try fh.seek(toOffset: 0)
        try fh.write(contentsOf: merged)

        _ = try DiskValidator.run(["/usr/sbin/diskutil", "mount", partition], check: true)
    }

    // MARK: - WIM

    private func splitAndCopyWim(wimPath: URL, destinationRoot: String) throws {
        guard let wimlib = WimlibLocator.findBinary() else {
            throw FlashEngineError.missingWimlib
        }
        let outDir = URL(fileURLWithPath: destinationRoot).appendingPathComponent("sources", isDirectory: true)
        try fileManager.createDirectory(at: outDir, withIntermediateDirectories: true)
        let target = outDir.appendingPathComponent("install.swm")

        emit(ProgressEvent(stage: .copyWim, status: "progress", percent: 0, phase: "Splitting"))
        var code = try runWimlib([wimlib, "split", wimPath.path, target.path, "\(RufusConstants.wimPartSizeMB)"])
        if code == 0 { return }

        if code != RufusConstants.wimlibErrorUnsupported {
            cleanupSWM(in: outDir)
            throw FlashEngineError.io("wimlib-imagex split failed (exit \(code))")
        }

        // Solid LZMS fallback — matches upstream `_split_wim`.
        cleanupSWM(in: outDir)
        let tmp = fileManager.temporaryDirectory.appendingPathComponent("macos-rufus-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tmp) }
        let flat = tmp.appendingPathComponent("install.wim")

        emit(ProgressEvent(stage: .copyWim, status: "progress", percent: 0, phase: "Re-compressing (solid WIM)"))
        code = try runWimlib([wimlib, "export", wimPath.path, "all", flat.path, "--compress=LZX"])
        if code != 0 {
            throw FlashEngineError.io("wimlib-imagex export failed (exit \(code))")
        }
        emit(ProgressEvent(stage: .copyWim, status: "progress", percent: 0, phase: "Splitting"))
        code = try runWimlib([wimlib, "split", flat.path, target.path, "\(RufusConstants.wimPartSizeMB)"])
        if code != 0 {
            cleanupSWM(in: outDir)
            throw FlashEngineError.io("wimlib-imagex split failed (exit \(code))")
        }
    }

    private func copyWimDirect(wimPath: URL, destinationRoot: String) throws {
        let outDir = URL(fileURLWithPath: destinationRoot).appendingPathComponent("sources", isDirectory: true)
        try fileManager.createDirectory(at: outDir, withIntermediateDirectories: true)
        let dest = outDir.appendingPathComponent(wimPath.lastPathComponent)
        let total = try fileSize(wimPath)
        let src = try FileHandle(forReadingFrom: wimPath)
        defer { try? src.close() }
        fileManager.createFile(atPath: dest.path, contents: nil)
        // FileHandle(forWritingTo:) throws and returns a non-optional handle (unlike forUpdatingAtPath:).
        let dst: FileHandle
        do {
            dst = try FileHandle(forWritingTo: dest)
        } catch {
            throw FlashEngineError.io("Cannot write \(dest.path): \(error.localizedDescription)")
        }
        defer { try? dst.close() }
        var done: UInt64 = 0
        let chunk = RufusConstants.ddChunkSize
        while true {
            let data = try src.read(upToCount: chunk) ?? Data()
            if data.isEmpty { break }
            try dst.write(contentsOf: data)
            done += UInt64(data.count)
            emit(ProgressEvent(stage: .copyWim, status: "progress", done: done, total: total))
        }
    }

    private func runWimlib(_ args: [String]) throws -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: args[0])
        proc.arguments = Array(args.dropFirst())
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus
    }

    private func cleanupSWM(in dir: URL) {
        let files = (try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.lastPathComponent.lowercased().hasPrefix("install") && f.pathExtension.lowercased() == "swm" {
            try? fileManager.removeItem(at: f)
        }
    }

    // MARK: - ISO attach / copy helpers

    private struct Attached {
        var mountPoint: String
        var device: String
    }

    private func attachISO(_ url: URL) throws -> Attached {
        let data = try DiskValidator.run([
            "/usr/bin/hdiutil", "attach", "-plist", "-nobrowse", "-readonly", url.path,
        ])
        let dict = try DiskPlistParser.parseDictionary(data)
        guard let entities = dict["system-entities"] as? [[String: Any]] else {
            throw FlashEngineError.io("hdiutil attach: no system-entities")
        }
        var mountPoint: String?
        var device = ""
        for entity in entities {
            if let mp = entity["mount-point"] as? String, !mp.isEmpty { mountPoint = mp }
            if let dev = entity["dev-entry"] as? String { device = dev }
        }
        guard let mp = mountPoint else {
            throw FlashEngineError.io("ISO attached but not mounted")
        }
        return Attached(mountPoint: mp, device: device)
    }

    private func detach(_ device: String) throws {
        _ = try DiskValidator.run(["/usr/bin/hdiutil", "detach", device, "-quiet"], check: false)
    }

    private func findWim(in mountPoint: String) -> URL? {
        let sources = URL(fileURLWithPath: mountPoint).appendingPathComponent("sources")
        for name in ["install.wim", "install.esd"] {
            let url = sources.appendingPathComponent(name)
            if fileManager.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    private func copyTree(from srcRoot: String, to dstRoot: String, skippingWim: Bool) throws {
        let srcURL = URL(fileURLWithPath: srcRoot, isDirectory: true)
        let dstURL = URL(fileURLWithPath: dstRoot, isDirectory: true)
        let enumerator = fileManager.enumerator(at: srcURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        var files: [URL] = []
        while let item = enumerator?.nextObject() as? URL {
            let values = try item.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { continue }
            if skippingWim {
                let name = item.lastPathComponent.lowercased()
                if name == "install.wim" || name == "install.esd" { continue }
            }
            files.append(item)
        }
        let total = UInt64(files.count)
        var done: UInt64 = 0
        emit(ProgressEvent(stage: .copyFiles, status: "progress", done: done, total: total, filename: ""))
        for file in files {
            let rel = file.path.replacingOccurrences(of: srcURL.path, with: "")
            let dest = dstURL.appendingPathComponent(String(rel.drop(while: { $0 == "/" })))
            try fileManager.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: dest.path) {
                try fileManager.removeItem(at: dest)
            }
            try fileManager.copyItem(at: file, to: dest)
            done += 1
            emit(ProgressEvent(stage: .copyFiles, status: "progress", done: done, total: total, filename: file.lastPathComponent))
        }
    }

    private func assertNoOversizedFiles(in root: String) throws {
        let enumerator = fileManager.enumerator(atPath: root)
        while let rel = enumerator?.nextObject() as? String {
            let full = (root as NSString).appendingPathComponent(rel)
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: full, isDirectory: &isDir), !isDir.boolValue else { continue }
            let size = try fileSize(URL(fileURLWithPath: full))
            if FAT32.exceedsMaxFileSize(size) {
                throw WritePlanBuilder.Error.fileTooLargeForFAT32(name: (rel as NSString).lastPathComponent, size: size)
            }
        }
    }

    private func caseInsensitiveExists(root: String, relative: String) -> Bool {
        var url = URL(fileURLWithPath: root, isDirectory: true)
        for part in relative.split(separator: "/") {
            let contents = (try? fileManager.contentsOfDirectory(atPath: url.path)) ?? []
            guard let match = contents.first(where: { $0.caseInsensitiveCompare(String(part)) == .orderedSame }) else {
                return false
            }
            url.appendPathComponent(match)
        }
        return fileManager.fileExists(atPath: url.path)
    }

    private func fileSize(_ url: URL) throws -> UInt64 {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        return UInt64(values.fileSize ?? 0)
    }
}

/// Local copy of WimlibLocator for the helper target (also in the app).
enum WimlibLocator {
    static func findBinary() -> String? {
        for candidate in WimlibSupport.candidateBinaries
        where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return nil
    }
}
#endif
