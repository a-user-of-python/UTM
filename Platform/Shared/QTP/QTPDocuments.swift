//
// Copyright © 2026 QTP contributors. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
// QTP modification: added for .qtp pack import in this UTM fork.
// Based on UTM (Apache-2.0); not endorsed by the UTM project.
//

import Foundation

/// One file found in the app Documents folder.
struct QTPDocumentItem: Identifiable, Hashable {
    let url: URL
    let sizeBytes: Int64

    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var sizeLabel: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

enum QTPDocumentsError: LocalizedError {
    case vmRunning
    case notQemuVM
    case packTooLarge

    var errorDescription: String? {
        switch self {
        case .vmRunning:
            return "Stop the VM before applying a pack."
        case .notQemuVM:
            return "Packs apply to QEMU VMs only."
        case .packTooLarge:
            return "Pack file is too large to be a .qtp pack."
        }
    }
}

/// Documents-folder import: no file picker anywhere. The signing
/// profile used on device has no file-picker permission, so packs
/// and OS images are copied into this app's Documents folder with
/// the Files app (UIFileSharingEnabled) and listed from there.
enum QTPDocuments {
    static let imageExtensions: Set<String> = [
        "iso", "img", "qcow2", "vhd", "vhdx", "vmdk", "dmg", "raw", "vdi",
    ]

    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private static func scan(extensions: Set<String>) -> [QTPDocumentItem] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: documentsURL,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]) else {
            return []
        }
        return urls.compactMap { url in
            guard extensions.contains(url.pathExtension.lowercased()) else {
                return nil
            }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true else {
                return nil
            }
            return QTPDocumentItem(url: url, sizeBytes: Int64(values?.fileSize ?? 0))
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func packs() -> [QTPDocumentItem] {
        scan(extensions: ["qtp"])
    }

    static func osImages() -> [QTPDocumentItem] {
        scan(extensions: imageExtensions)
    }

    /// Validate + resolve a pack file against this host. Throws with
    /// every validation problem listed; nothing is written.
    static func preview(packAt url: URL, mode: String?) throws -> QTPImportResult {
        let data = try Data(contentsOf: url)
        guard data.count <= 1_048_576 else {
            throw QTPDocumentsError.packTooLarge
        }
        #if WITH_QEMU_TCI
        let jitAvailable = false
        #else
        let jitAvailable = Main.jitAvailable
        #endif
        let options = QTPImportOptions(
            mode: mode,
            hostRAMMB: Int(ProcessInfo.processInfo.physicalMemory / 1_048_576),
            hostCoreCount: ProcessInfo.processInfo.activeProcessorCount,
            platform: "ios",
            jitAvailable: jitAvailable)
        return try QTPUTMImporter.importPack(data, options: options)
    }

    /// Apply a previewed pack to a stopped QEMU VM through native
    /// configuration fields only. Returns notes for every field that
    /// could not be expressed natively, so nothing is silently lost.
    /// AdditionalArguments is never written from pack data.
    @MainActor
    static func apply(_ result: QTPImportResult, to vm: VMData, data: UTMData) async throws -> [String] {
        guard vm.isModifyAllowed && !vm.hasSuspendState else {
            throw QTPDocumentsError.vmRunning
        }
        guard let config = vm.config as? UTMQemuConfiguration else {
            throw QTPDocumentsError.notQemuVM
        }
        let values = result.utmConfig
        var notes: [String] = []

        config.system.memorySize = values.memoryMB
        config.system.cpuCount = values.cpuCount
        config.system.jitCacheSize = values.tcgTBSizeMB
        config.system.isForceMulticore = values.tcgThreading == "multi"
        config.qemu.hasBalloonDevice = values.balloonEnabled

        let arch = config.system.architecture
        if arch.cpuType.allRawValues.contains(values.cpuModel) {
            config.system.cpu = AnyQEMUConstant(rawValue: values.cpuModel)!
        } else {
            notes.append("CPU model '\(values.cpuModel)' is not offered for \(arch.rawValue); kept '\(config.system.cpu.rawValue)'.")
        }
        config.system.cpuFlagsAdd = values.cpuFeaturesEnable.compactMap { AnyQEMUConstant(rawValue: $0) }
        config.system.cpuFlagsRemove = values.cpuFeaturesDisable.compactMap { AnyQEMUConstant(rawValue: $0) }
        if config.system.cpu.rawValue == arch.cpuType.default.rawValue
            && (!values.cpuFeaturesEnable.isEmpty || !values.cpuFeaturesDisable.isEmpty) {
            notes.append("CPU flags are only emitted with a non-default CPU model in UTM; they are saved but may not take effect.")
        }

        if !config.displays.isEmpty {
            if arch.displayDeviceType.allRawValues.contains(values.displayDevice) {
                config.displays[0].hardware = AnyQEMUConstant(rawValue: values.displayDevice)!
            } else {
                notes.append("Display device '\(values.displayDevice)' is not offered for \(arch.rawValue); kept '\(config.displays[0].hardware.rawValue)'.")
            }
        }
        if !config.networks.isEmpty {
            if arch.networkDeviceType.allRawValues.contains(values.networkDevice) {
                config.networks[0].hardware = AnyQEMUConstant(rawValue: values.networkDevice)!
            } else {
                notes.append("Network device '\(values.networkDevice)' is not offered for \(arch.rawValue); kept '\(config.networks[0].hardware.rawValue)'.")
            }
        }

        let interfaceMap: [String: QEMUDriveInterface] = [
            "virtio": .virtio, "ide": .ide, "scsi": .scsi,
            "nvme": .nvme, "usb": .usb, "sd": .sd,
        ]
        if let interface = interfaceMap[values.diskInterface.lowercased()] {
            for index in config.drives.indices where config.drives[index].imageType == .disk {
                config.drives[index].interface = interface
            }
        } else {
            notes.append("Disk interface '\(values.diskInterface)' has no UTM equivalent; drives unchanged.")
        }

        // Fields with no native UTM home are reported, never faked.
        if values.icountShift != nil {
            notes.append("icount shift is not applied (no native UTM field).")
        }
        if values.displayRefreshHzCap != nil {
            notes.append("Refresh cap \(values.displayRefreshHzCap!) Hz is not applied yet (frontend pacing, future work).")
        }
        notes.append("Display cap \(values.displayWidth)x\(values.displayHeight) is not applied (UTM negotiates resolution with the guest).")
        if values.networkMTU != nil {
            notes.append("Network MTU is not applied (no native UTM field).")
        }
        if values.balloonTargetMB != nil {
            notes.append("Balloon target is not applied (runtime-only, future work).")
        }

        try await data.save(vm: vm)

        // Provenance sidecar at bundle root: survives Data/ cleanup,
        // ignored by stock UTM, no host paths, no calibration.
        let provenance: [String: Any] = [
            "packID": result.packID,
            "packVersion": result.packVersion,
            "title": result.title,
            "evidenceStatus": result.evidenceStatus,
            "mode": result.mode ?? "",
            "appliedAt": ISO8601DateFormatter().string(from: Date()),
            "diagnostics": result.diagnostics,
            "notes": notes,
        ]
        if let json = try? JSONSerialization.data(withJSONObject: provenance, options: [.prettyPrinted, .sortedKeys]) {
            try? json.write(to: vm.pathUrl.appendingPathComponent("qtp.json"))
        }
        return notes
    }

    /// Create a VM from an OS image found in Documents. Architecture
    /// is guessed from the filename (arm64/aarch64 vs x86_64/x64),
    /// defaulting to aarch64 on this device class. ISO = CD boot
    /// drive plus a new 64 GiB disk; other images = boot disk.
    @MainActor
    static func createVM(fromImage image: QTPDocumentItem, data: UTMData) async throws -> VMData {
        let lower = image.name.lowercased()
        let isX86 = lower.contains("x86_64") || lower.contains("x64") || lower.contains("amd64")
        let arch: QEMUArchitecture = isX86 ? .x86_64 : .aarch64
        let target: any QEMUTarget = arch.targetType.default

        let config = UTMQemuConfiguration()
        config.information.name = (image.name as NSString).deletingPathExtension
        config.system.architecture = arch
        config.system.target = target
        config.reset(forArchitecture: arch, target: target)
        config.system.memorySize = 4096
        config.system.cpuCount = 4
        config.qemu.hasUefiBoot = true
        if lower.contains("windows") || lower.contains("win11") || lower.contains("win10") {
            config.qemu.hasTPMDevice = true
            config.qemu.hasPreloadedSecureBootKeys = true
            config.qemu.hasRTCLocalTime = true
        }

        let isISO = image.url.pathExtension.lowercased() == "iso"
        var bootDrive = UTMQemuConfigurationDrive(
            forArchitecture: arch, target: target, isExternal: isISO)
        bootDrive.imageURL = image.url
        if !isISO {
            bootDrive.imageType = .disk
            bootDrive.interface = arch == .aarch64 && lower.contains("windows")
                ? .nvme
                : UTMQemuConfigurationDrive.defaultInterface(
                    forArchitecture: arch, target: target, imageType: .disk)
        }
        config.drives.append(bootDrive)
        if isISO {
            var disk = UTMQemuConfigurationDrive()
            disk.sizeMib = 64 * 1024
            disk.imageType = .disk
            disk.interface = arch == .aarch64 && lower.contains("windows")
                ? .nvme
                : UTMQemuConfigurationDrive.defaultInterface(
                    forArchitecture: arch, target: target, imageType: .disk)
            config.drives.append(disk)
        }
        return try await data.create(config: config)
    }
}
