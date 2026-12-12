#if os(macOS)
import AppKit
import Combine
import Foundation
import RufusCore
import UniformTypeIdentifiers

/// Unprivileged session state for the SwiftUI UI. Disk writes go through the helper.
@MainActor
final class FlashSession: ObservableObject {
    @Published var disks: [DiskIdentity] = []
    @Published var selectedDisk: DiskIdentity?
    @Published var imageURL: URL?
    @Published var probe: ImageProbe?
    @Published var linuxOptions = LinuxWriteOptions(mode: .dd)
    @Published var plan: WritePlan?
    @Published var planError: String?
    @Published var progress: ProgressEvent?
    @Published var isFlashing = false
    @Published var statusMessage = "Select a local .iso or .img and an external disk."
    @Published var helperStatus = "Helper not registered"
    @Published var strongConfirmText = ""
    @Published var wimlibAvailable = false
    @Published var showStrongConfirm = false

    private let diskLister = DiskLister()
    private let helper = HelperClient()

    var confirmationPolicy: ConfirmationPolicy? {
        guard let disk = selectedDisk else { return nil }
        return SafetyChecks.confirmationPolicy(for: disk)
    }

    func refreshDisks() {
        do {
            disks = try diskLister.listExternalPhysicalDisks()
            if let selected = selectedDisk,
               !disks.contains(where: { $0.bsdName == selected.bsdName && $0.diskUUID == selected.diskUUID }) {
                selectedDisk = nil
            }
            statusMessage = disks.isEmpty
                ? "No external physical disks detected."
                : "Found \(disks.count) external disk(s)."
        } catch {
            statusMessage = "Disk list failed: \(error.localizedDescription)"
        }
    }

    func refreshWimlib() {
        wimlibAvailable = WimlibLocator.findBinary() != nil
    }

    func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            UTType(filenameExtension: "iso") ?? .data,
            UTType(filenameExtension: "img") ?? .data,
        ]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a local Windows/Linux ISO or raw .img (no download in this build)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        imageURL = url
        recomputePlan()
    }

    func recomputePlan() {
        plan = nil
        planError = nil
        probe = nil
        guard let url = imageURL else { return }

        switch ImageValidation.validatedExtension(path: url.path) {
        case .failure(let err):
            planError = err.description
            return
        case .success:
            break
        }

        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            let size = UInt64(values.fileSize ?? 0)
            if url.pathExtension.lowercased() == "img" {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: 1024) ?? Data()
                switch ImageValidation.probeRawImage(path: url.path, data: data, size: size) {
                case .success(let p):
                    probe = p
                    linuxOptions = WritePlanBuilder.defaultLinuxOptions(for: p)
                case .failure(let err):
                    planError = err.description
                    return
                }
            } else {
                // Mount via hdiutil to classify; unmount afterwards.
                let mounted = try ISOMounter.mount(url)
                defer { try? ISOMounter.unmount(mounted.device) }
                let hybrid: Bool = {
                    guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
                    defer { try? fh.close() }
                    let sector = (try? fh.read(upToCount: 512)) ?? Data()
                    return ImageValidation.isHybridISO(sector512: sector)
                }()
                let exists: (String) -> Bool = { rel in
                    Self.pathExistsCaseInsensitive(root: mounted.mountPoint, relative: rel)
                }
                let p = ImageValidation.classifyMountedISO(
                    path: url.path,
                    size: size,
                    label: url.deletingPathExtension().lastPathComponent,
                    pathExists: exists,
                    hybrid: hybrid
                )
                probe = p
                if p.kind == .linux {
                    linuxOptions = WritePlanBuilder.defaultLinuxOptions(for: p)
                }
            }
        } catch {
            planError = error.localizedDescription
            return
        }

        guard let probe else { return }
        let wimSize: UInt64? = nil // refined after mount in helper; UI uses probe size for capacity
        let result = WritePlanBuilder.plan(
            probe: probe,
            linuxOptions: probe.kind == .linux ? linuxOptions : nil,
            windowsWimSize: wimSize,
            wimlibAvailable: wimlibAvailable
        )
        switch result {
        case .success(let p):
            plan = p
        case .failure(let err):
            planError = err.description
        }
    }

    func registerHelper() async {
        do {
            try await helper.register()
            helperStatus = "Helper registered (SMAppService)"
        } catch {
            helperStatus = "Helper registration failed: \(error.localizedDescription)"
        }
    }

    func startFlash() async {
        guard let disk = selectedDisk, let url = imageURL, let probe else {
            statusMessage = "Pick an image and a disk first."
            return
        }
        if let policy = confirmationPolicy, policy.requiresStrongConfirmation {
            let expected = disk.bsdName
            guard strongConfirmText == expected else {
                showStrongConfirm = true
                statusMessage = "Type \(expected) to confirm writing to this large/non-removable disk."
                return
            }
        }

        let imageSize = probe.size
        // Capacity check in UI as well (helper re-checks). Upstream Windows CLI skipped this.
        if imageSize > disk.totalSize {
            statusMessage = SafetyChecks.Failure.diskTooSmall(image: imageSize, disk: disk.totalSize).description
            return
        }

        let request = FlashRequest(
            imagePath: url.path,
            disk: disk,
            linux: probe.kind == .linux ? linuxOptions : nil,
            imageSize: imageSize,
            wimlibAvailable: wimlibAvailable
        )

        isFlashing = true
        statusMessage = "Starting privileged write…"
        do {
            try await helper.flash(request) { [weak self] event in
                Task { @MainActor in
                    self?.progress = event
                    if event.stage == .error {
                        self?.statusMessage = event.message ?? "Flash failed"
                        self?.isFlashing = false
                    } else if event.stage == .complete {
                        self?.statusMessage = "Done. Safe to unplug."
                        self?.isFlashing = false
                    }
                }
            }
        } catch {
            statusMessage = error.localizedDescription
            isFlashing = false
        }
    }

    private static func pathExistsCaseInsensitive(root: String, relative: String) -> Bool {
        var url = URL(fileURLWithPath: root, isDirectory: true)
        for part in relative.split(separator: "/") {
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            guard let match = contents.first(where: { $0.caseInsensitiveCompare(String(part)) == .orderedSame }) else {
                return false
            }
            url.appendPathComponent(match)
        }
        return FileManager.default.fileExists(atPath: url.path)
    }
}
#endif
