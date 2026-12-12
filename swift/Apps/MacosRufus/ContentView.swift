#if os(macOS)
import SwiftUI
import RufusCore

struct ContentView: View {
    @EnvironmentObject private var session: FlashSession

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            imagePicker
            diskPicker
            options
            confirmation
            progress
            actions
            footer
        }
        .padding(20)
        .onAppear {
            session.refreshDisks()
            session.refreshWimlib()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("macos-rufus")
                .font(.largeTitle.weight(.semibold))
            Text("Native Swift UI — local ISO/.img only. ISO download is TODO (upstream uses Playwright).")
                .foregroundStyle(.secondary)
                .font(.callout)
        }
    }

    private var imagePicker: some View {
        GroupBox("Image") {
            HStack {
                Text(session.imageURL?.path ?? "No image selected")
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Choose…") { session.pickImage() }
            }
            if let probe = session.probe {
                Text("Detected: \(probe.kind.rawValue) · \(ByteFormatting.format(probe.size))"
                     + (probe.hybrid ? " · hybrid" : "")
                     + (probe.raw ? " · raw" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let err = session.planError {
                Text(err).foregroundStyle(.red).font(.callout)
            }
        }
    }

    private var diskPicker: some View {
        GroupBox("Target disk") {
            HStack {
                Picker("Disk", selection: $session.selectedDisk) {
                    Text("Select…").tag(Optional<DiskIdentity>.none)
                    ForEach(session.disks, id: \.bsdName) { disk in
                        Text("\(disk.deviceNode) — \(disk.mediaName) (\(ByteFormatting.format(disk.totalSize)), \(disk.busProtocol))")
                            .tag(Optional(disk))
                    }
                }
                .labelsHidden()
                Button("Refresh") { session.refreshDisks() }
            }
        }
    }

    private var options: some View {
        GroupBox("Write options") {
            if session.probe?.kind == .linux {
                Picker("Mode", selection: $session.linuxOptions.mode) {
                    Text("DD (raw / live)").tag(LinuxWriteMode.dd)
                    Text("File copy (UEFI)").tag(LinuxWriteMode.copy)
                }
                .pickerStyle(.segmented)
                // Single-parameter onChange remains available for macOS 13 (deployment target).
                // The two-parameter form requires macOS 14+.
                .onChange(of: session.linuxOptions.mode) { _ in session.recomputePlan() }

                if session.linuxOptions.mode == .dd {
                    Toggle("Verify after write", isOn: $session.linuxOptions.verify)
                } else {
                    Picker("Scheme", selection: $session.linuxOptions.scheme) {
                        Text("MBR").tag(PartitionScheme.mbr)
                        Text("GPT").tag(PartitionScheme.gpt)
                    }
                    TextField("Volume label", text: $session.linuxOptions.label)
                }
            } else {
                Text("Windows path: FAT32 + MBR. Large install.wim is split with wimlib-imagex.")
                    .font(.callout)
                Text(session.wimlibAvailable
                      ? "wimlib-imagex: found"
                      : "wimlib-imagex: not found — \(WimlibSupport.brewInstallHint)")
                    .font(.caption)
                    .foregroundStyle(session.wimlibAvailable ? Color.secondary : Color.orange)
            }
        }
    }

    private var confirmation: some View {
        Group {
            if let policy = session.confirmationPolicy, policy.requiresStrongConfirmation {
                GroupBox("Extra confirmation required") {
                    ForEach(policy.reasons, id: \.self) { reason in
                        Text("• \(reason)").font(.callout)
                    }
                    Text("Type the BSD name (\(session.selectedDisk?.bsdName ?? "?")) to enable Flash:")
                        .font(.caption)
                    TextField("diskN", text: $session.strongConfirmText)
                }
            }
        }
    }

    private var progress: some View {
        GroupBox("Progress") {
            if let event = session.progress {
                Text("\(event.stage.rawValue) \(event.status ?? "") \(event.phase ?? "") \(event.message ?? "")")
                if let fraction = event.fractionComplete {
                    ProgressView(value: fraction)
                } else if session.isFlashing {
                    ProgressView()
                }
            } else {
                Text(session.statusMessage)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var actions: some View {
        HStack {
            Button("Register helper") {
                Task { await session.registerHelper() }
            }
            Spacer()
            Button("Flash") {
                Task { await session.startFlash() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(session.isFlashing || session.selectedDisk == nil || session.imageURL == nil)
        }
    }

    private var footer: some View {
        Text(session.helperStatus)
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}

#endif
