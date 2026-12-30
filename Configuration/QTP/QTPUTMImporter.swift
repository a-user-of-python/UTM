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

/// Options for importing a pack into a UTM-class frontend.
///
/// Capability flags default to `false` (conservative): the caller
/// enables only what the frontend actually supports, and every
/// downgrade is reported in `QTPImportResult.diagnostics`, never
/// silent. Intent is never reported as capability.
public struct QTPImportOptions {
    /// Pack mode to apply over the base config (e.g. "sustained").
    public var mode: String?
    /// Host RAM for the 60%-of-host clamp; nil skips the clamp.
    public var hostRAMMB: Int?
    /// Host core count for the vCPU/iothread clamps; nil skips them.
    public var hostCoreCount: Int?
    public var platform: String
    public var jitAvailable: Bool
    /// Driver names the guest is known to have. `nil` = unknown:
    /// declared drivers are reported and no fallback device is
    /// substituted on a guess. An empty list means "known to have
    /// none", so declared fallbacks apply.
    public var guestDriversAvailable: [String]?
    public var snapshotResumeSupported: Bool
    public var ioThreadsSupported: Bool
    public var hugepagesSupported: Bool
    public var ioUringSupported: Bool
    /// Path substituted into the `-drive file=` argument. The default
    /// placeholder makes clear the frontend owns the real drive path.
    public var diskImagePath: String

    public init(mode: String? = nil,
                hostRAMMB: Int? = nil,
                hostCoreCount: Int? = nil,
                platform: String = "ios",
                jitAvailable: Bool = false,
                guestDriversAvailable: [String]? = nil,
                snapshotResumeSupported: Bool = false,
                ioThreadsSupported: Bool = false,
                hugepagesSupported: Bool = false,
                ioUringSupported: Bool = false,
                diskImagePath: String = "<disk>") {
        self.mode = mode
        self.hostRAMMB = hostRAMMB
        self.hostCoreCount = hostCoreCount
        self.platform = platform
        self.jitAvailable = jitAvailable
        self.guestDriversAvailable = guestDriversAvailable
        self.snapshotResumeSupported = snapshotResumeSupported
        self.ioThreadsSupported = ioThreadsSupported
        self.hugepagesSupported = hugepagesSupported
        self.ioUringSupported = ioUringSupported
        self.diskImagePath = diskImagePath
    }
}

/// Semantic UTM configuration values produced by an import.
///
/// These are the values a UTM-class frontend writes into its VM
/// configuration (system CPU/memory, display, drive, network, input)
/// plus frontend-applied settings that are not QEMU argv (refresh
/// cap, disk image creation options, hugepages, snapshot policy).
/// Field names here are this module's own; mapping them onto a
/// specific UTM fork's configuration types is the integration step
/// and must be checked against that fork's source.
public struct UTMConfigValues: Equatable {
    public var cpuModel: String
    public var cpuFeaturesEnable: [String]
    public var cpuFeaturesDisable: [String]
    public var cpuCount: Int
    public var cpuTopologySockets: Int
    public var cpuTopologyCores: Int
    public var cpuTopologyThreads: Int
    public var tcgTBSizeMB: Int
    public var tcgThreading: String
    public var icountShift: Int?
    public var memoryMB: Int
    public var balloonEnabled: Bool
    public var balloonTargetMB: Int?
    public var memoryPrealloc: Bool
    public var hugepagesMode: String
    public var hugepagesSizeMB: Int?
    public var displayDevice: String
    public var displayWidth: Int
    public var displayHeight: Int
    public var displayRefreshHzCap: Int?
    public var diskInterface: String
    public var diskFormat: String
    public var diskCache: String
    public var diskAIO: String
    public var diskDiscard: String
    public var diskDetectZeroes: String
    public var diskQueues: Int
    public var diskClusterSizeKB: Int?
    public var diskPreallocation: String
    public var networkDevice: String
    public var networkMTU: Int?
    public var networkQueues: Int
    public var pointerDevice: String
    public var ioThreads: Int
    public var snapshotResume: String
    public var snapshotName: String?
    public var snapshotInvalidateOn: [String]
}

/// One thermal step as the frontend governor consumes it.
public struct QTPThermalStepValue: Equatable {
    public var name: String
    public var vcpusCap: Int?
    public var refreshHzCap: Int?
    public var resolutionScale: Double
}

/// The pack's thermal profile: step ladder + expected heat curve.
/// The governor that *applies* steps at runtime is the frontend's
/// (see docs/THERMAL-GOVERNOR.md); import only carries the profile.
public struct QTPThermalProfile: Equatable {
    public var steps: [QTPThermalStepValue]
    public var curve: [QTPThermalCurveEntry]
}

/// A driver declaration after import. `satisfied` is nil when guest
/// driver availability was unknown. Nothing here was bundled or
/// fetched; `source` is where the driver legitimately comes from.
public struct QTPDriverDeclaration: Equatable {
    public var name: String
    public var kind: String?
    public var source: String?
    public var fallbackDevice: String?
    public var satisfied: Bool?
}

public struct QTPImportResult {
    public var packID: String
    public var packVersion: String
    public var title: String
    public var evidenceStatus: String
    public var mode: String?
    public var utmConfig: UTMConfigValues
    /// QEMU argument fragment, in the same order the reference
    /// resolver (qtp/resolver.py) renders it.
    public var qemuArguments: [String]
    public var thermalProfile: QTPThermalProfile?
    public var driverDeclarations: [QTPDriverDeclaration]
    /// Every clamp, downgrade, fallback substitution, and warning.
    public var diagnostics: [String]
    /// Pack identity/evidence line plus the pack's rationale notes.
    public var explanation: [String]
}

/// Maps a validated pack to UTM config values + QEMU arguments.
///
/// Merge order: safe defaults (identical to qtp/resolver.py) <
/// pack config < selected mode. User settings in the frontend win
/// over the import result afterwards; import never overwrites a
/// value the user set explicitly in the UI.
public enum QTPUTMImporter {

    public static func importPack(_ data: Data,
                                  options: QTPImportOptions =
                                    QTPImportOptions()) throws
        -> QTPImportResult {
        try importPack(QTPPackParser.parse(data), options: options)
    }

    public static func importPack(_ pack: QTPPack,
                                  options: QTPImportOptions =
                                    QTPImportOptions()) throws
        -> QTPImportResult {
        if options.diskImagePath.contains(",")
            || options.diskImagePath.contains("\n") {
            throw QTPImportError.invalid(
                ["options.disk_image_path: must not contain commas or "
                    + "newlines (QEMU -drive syntax)"])
        }
        var diagnostics: [String] = []
        let base = pack.config
        var modeConfig: QTPConfig? = nil
        if let mode = options.mode {
            guard let variant = pack.modes[mode] else {
                let available = pack.modes.keys.sorted()
                    .joined(separator: ", ")
                throw QTPImportError.invalid(
                    ["mode '\(mode)' not in pack; available: "
                        + (available.isEmpty ? "(none)" : available)])
            }
            modeConfig = variant
        }
        let over = modeConfig

        // Resolved values: mode ?? pack ?? safe default.
        let tcgTBSizeMB = over?.tcg?.tbSizeMB ?? base.tcg?.tbSizeMB ?? 32
        var tcgThreading = over?.tcg?.threading
            ?? base.tcg?.threading ?? "single"
        // icount: an explicit null in the pack means off, which is
        // also the default, so ?? chaining is exact here.
        let icountShift = over?.tcg?.icountShift ?? base.tcg?.icountShift

        let cpuModel = over?.cpu?.model ?? base.cpu?.model ?? "max"
        var cpuCount = over?.cpu?.vcpus ?? base.cpu?.vcpus ?? 1
        var topoSockets = over?.cpu?.topology?.sockets
            ?? base.cpu?.topology?.sockets ?? 1
        var topoCores = over?.cpu?.topology?.cores
            ?? base.cpu?.topology?.cores ?? 1
        var topoThreads = over?.cpu?.topology?.threads
            ?? base.cpu?.topology?.threads ?? 1
        let featuresEnable = over?.cpu?.featuresEnable
            ?? base.cpu?.featuresEnable ?? []
        let featuresDisable = over?.cpu?.featuresDisable
            ?? base.cpu?.featuresDisable ?? []

        var memoryMB = over?.memory?.ramMB ?? base.memory?.ramMB ?? 512
        var balloon = over?.memory?.balloon ?? base.memory?.balloon
            ?? false
        var balloonTargetMB = over?.memory?.balloonTargetMB
            ?? base.memory?.balloonTargetMB
        let prealloc = over?.memory?.prealloc ?? base.memory?.prealloc
            ?? false
        var hugepagesMode = over?.memory?.hugepages?.mode
            ?? base.memory?.hugepages?.mode ?? "off"
        let hugepagesSizeMB = over?.memory?.hugepages?.sizeMB
            ?? base.memory?.hugepages?.sizeMB

        var displayDevice = over?.display?.device
            ?? base.display?.device ?? "virtio-gpu-pci"
        let displayWidth = over?.display?.maxWidth
            ?? base.display?.maxWidth ?? 1280
        let displayHeight = over?.display?.maxHeight
            ?? base.display?.maxHeight ?? 800
        let refreshHzCap = over?.display?.refreshHzCap
            ?? base.display?.refreshHzCap

        var diskInterface = over?.disk?.interface
            ?? base.disk?.interface ?? "virtio"
        let diskFormat = over?.disk?.format ?? base.disk?.format
            ?? "qcow2"
        let diskCache = over?.disk?.cache ?? base.disk?.cache
            ?? "writeback"
        var diskAIO = over?.disk?.aio ?? base.disk?.aio ?? "threads"
        let diskDiscard = over?.disk?.discard ?? base.disk?.discard
            ?? "ignore"
        let diskDetectZeroes = over?.disk?.detectZeroes
            ?? base.disk?.detectZeroes ?? "off"
        var diskQueues = over?.disk?.queues ?? base.disk?.queues ?? 1
        let diskClusterSizeKB = over?.disk?.clusterSizeKB
            ?? base.disk?.clusterSizeKB
        let diskPreallocation = over?.disk?.preallocation
            ?? base.disk?.preallocation ?? "off"

        var networkDevice = over?.network?.device
            ?? base.network?.device ?? "virtio-net-pci"
        let networkMTU = over?.network?.mtu ?? base.network?.mtu
        var networkQueues = over?.network?.queues
            ?? base.network?.queues ?? 1

        let pointer = over?.input?.pointer ?? base.input?.pointer
            ?? "usb-tablet"
        var ioThreads = over?.io?.ioThreads ?? base.io?.ioThreads ?? 0

        var snapshotResume = over?.snapshot?.resume
            ?? base.snapshot?.resume ?? "off"
        let snapshotName = over?.snapshot?.name ?? base.snapshot?.name
        let snapshotInvalidateOn = over?.snapshot?.invalidateOn
            ?? base.snapshot?.invalidateOn ?? []

        let driverRequirements = over?.drivers?.required
            ?? base.drivers?.required ?? []

        // --- clamps / capability gating (mirrors resolver clamp) ---
        if let hostRAMMB = options.hostRAMMB {
            let cap = max(256, Int(Double(hostRAMMB) * 0.6))
            if memoryMB > cap {
                diagnostics.append(
                    "memory.ram_mb clamped \(memoryMB) -> \(cap) "
                        + "(60% of host RAM)")
                memoryMB = cap
            }
        }
        if let cores = options.hostCoreCount, cpuCount > cores {
            diagnostics.append(
                "cpu.vcpus clamped \(cpuCount) -> \(cores) "
                    + "(host core count)")
            cpuCount = cores
        }
        if topoSockets * topoCores * topoThreads != cpuCount {
            diagnostics.append(
                "cpu.topology reset to 1x\(cpuCount)x1 (topology did "
                    + "not multiply to cpu.vcpus after merge/clamp)")
            topoSockets = 1
            topoCores = cpuCount
            topoThreads = 1
        }
        if tcgThreading == "multi" && !options.jitAvailable
            && options.platform == "ios" {
            diagnostics.append(
                "tcg.threading downgraded multi -> single (host policy)")
            tcgThreading = "single"
        }
        if diskAIO == "io_uring" && !options.ioUringSupported {
            diagnostics.append(
                "disk.aio downgraded io_uring -> threads "
                    + "(host has no io_uring)")
            diskAIO = "threads"
        }
        if diskAIO == "native" && diskCache != "none" {
            diagnostics.append(
                "disk.aio native requires cache=none; "
                    + "downgraded to threads")
            diskAIO = "threads"
        }
        if hugepagesMode == "prefer" || hugepagesMode == "require" {
            if !options.hugepagesSupported {
                diagnostics.append(
                    "memory.hugepages \(hugepagesMode) -> off "
                        + "(host/frontend cannot provide hugepages)")
                hugepagesMode = "off"
            }
        }
        if let target = balloonTargetMB, target >= memoryMB {
            diagnostics.append(
                "memory.balloon_target_mb dropped "
                    + "(must be below ram_mb)")
            balloonTargetMB = nil
        }
        if ioThreads > 0 && !options.ioThreadsSupported {
            diagnostics.append(
                "io.iothreads -> 0 (frontend does not support "
                    + "iothreads)")
            ioThreads = 0
        }
        if let cores = options.hostCoreCount, ioThreads > cores {
            diagnostics.append(
                "io.iothreads clamped \(ioThreads) -> \(cores) "
                    + "(host core count)")
            ioThreads = cores
        }
        if diskQueues > 1 && ioThreads == 0 {
            diagnostics.append(
                "disk.queues \(diskQueues) -> 1 (multiqueue without "
                    + "iothreads only adds contention here)")
            diskQueues = 1
        }
        if networkQueues > 1 && ioThreads == 0 {
            diagnostics.append(
                "network.queues \(networkQueues) -> 1 (multiqueue "
                    + "without iothreads only adds contention here)")
            networkQueues = 1
        }
        if snapshotResume == "prefer" || snapshotResume == "require" {
            if !options.snapshotResumeSupported {
                diagnostics.append(
                    "snapshot.resume \(snapshotResume) -> off "
                        + "(frontend cannot resume snapshots)")
                snapshotResume = "off"
            } else if snapshotName == nil {
                diagnostics.append(
                    "snapshot.resume -> off (no snapshot named)")
                snapshotResume = "off"
            }
        }

        // --- declared drivers (declare-only) ---
        var declarations: [QTPDriverDeclaration] = []
        for req in driverRequirements {
            var satisfied: Bool? = nil
            if let available = options.guestDriversAvailable {
                if available.contains(req.name) {
                    satisfied = true
                } else {
                    satisfied = false
                    switch (req.kind, req.fallbackDevice) {
                    case ("virtio-net", let fallback?):
                        diagnostics.append(
                            "driver \(req.name) not in guest; "
                                + "network.device \(networkDevice) -> "
                                + "\(fallback) (declared fallback)")
                        networkDevice = fallback
                    case ("virtio-blk", let fallback?):
                        diagnostics.append(
                            "driver \(req.name) not in guest; "
                                + "disk.interface \(diskInterface) -> "
                                + "\(fallback) (declared fallback)")
                        diskInterface = fallback
                    case ("virtio-gpu", let fallback?):
                        diagnostics.append(
                            "driver \(req.name) not in guest; "
                                + "display.device \(displayDevice) -> "
                                + "\(fallback) (declared fallback)")
                        displayDevice = fallback
                    case ("balloon", _?):
                        diagnostics.append(
                            "driver \(req.name) not in guest; balloon "
                                + "disabled (declared fallback)")
                        balloon = false
                    default:
                        diagnostics.append(
                            "WARNING driver \(req.name) declared "
                                + "required but not in guest and no "
                                + "fallback declared; device may not "
                                + "work")
                    }
                }
            } else {
                diagnostics.append(
                    "driver \(req.name) declared "
                        + "(\(req.source ?? "source undeclared")); "
                        + "guest driver availability unknown, no "
                        + "fallback applied")
            }
            declarations.append(QTPDriverDeclaration(
                name: req.name, kind: req.kind, source: req.source,
                fallbackDevice: req.fallbackDevice,
                satisfied: satisfied))
        }

        // --- QEMU argv (reference resolver order) ---
        var argv: [String] = []
        argv += ["-accel",
                 "tcg,tb-size=\(tcgTBSizeMB),thread=\(tcgThreading)"]
        if let icountShift = icountShift {
            argv += ["-icount", "shift=\(icountShift)"]
        }
        var model = cpuModel
        for feature in featuresEnable { model += ",+\(feature)" }
        for feature in featuresDisable { model += ",-\(feature)" }
        argv += ["-cpu", model]
        argv += ["-smp", "\(cpuCount),sockets=\(topoSockets),"
                    + "cores=\(topoCores),threads=\(topoThreads)"]
        argv += ["-m", String(memoryMB)]
        if prealloc { argv += ["-mem-prealloc"] }
        if balloon { argv += ["-device", "virtio-balloon-pci"] }
        argv += ["-device",
                 "\(displayDevice),xres=\(displayWidth),"
                    + "yres=\(displayHeight)"]
        if ioThreads > 0 {
            for index in 0..<ioThreads {
                argv += ["-object", "iothread,id=iothread\(index)"]
            }
        }
        var drive = "file=\(options.diskImagePath),format=\(diskFormat),"
            + "cache=\(diskCache),aio=\(diskAIO)"
        if diskDiscard != "ignore" { drive += ",discard=\(diskDiscard)" }
        if diskDetectZeroes != "off" {
            drive += ",detect-zeroes=\(diskDetectZeroes)"
        }
        if ioThreads > 0 { drive += ",iothread=iothread0" }
        argv += ["-drive", drive]
        if diskInterface == "virtio" && diskQueues > 1 {
            argv += ["-device",
                     "virtio-blk-pci,num-queues=\(diskQueues)"]
        }
        var netdev = "user,id=net0"
        if let networkMTU = networkMTU { netdev += ",mtu=\(networkMTU)" }
        argv += ["-netdev", netdev]
        var netDevice = networkDevice + ",netdev=net0"
        if networkQueues > 1 && networkDevice.contains("virtio") {
            netDevice += ",mq=on"
        }
        argv += ["-device", netDevice]
        argv += ["-device", pointer]
        if (snapshotResume == "prefer" || snapshotResume == "require"),
           let snapshotName = snapshotName {
            argv += ["-loadvm", snapshotName]
        }

        // --- thermal profile ---
        let thermalSteps = over?.thermal?.steps ?? base.thermal?.steps
        let thermalCurve = over?.thermal?.curve ?? base.thermal?.curve
            ?? []
        var thermalProfile: QTPThermalProfile? = nil
        if let thermalSteps = thermalSteps, !thermalSteps.isEmpty {
            thermalProfile = QTPThermalProfile(
                steps: thermalSteps.map {
                    QTPThermalStepValue(
                        name: $0.name, vcpusCap: $0.vcpusCap,
                        refreshHzCap: $0.refreshHzCap,
                        resolutionScale: $0.resolutionScale ?? 1.0)
                },
                curve: thermalCurve)
        } else {
            diagnostics.append(
                "thermal: pack declares no step ladder; frontend "
                    + "default governor behaviour applies")
        }

        var explanation = [
            "pack \(pack.id) v\(pack.version) imported"
                + (options.mode.map { "; mode: \($0)" } ?? "")
                + "; evidence: \(pack.evidence.status)"
        ]
        for path in pack.rationale.keys.sorted() {
            if let note = pack.rationale[path] {
                explanation.append("\(path): \(note)")
            }
        }

        let utmConfig = UTMConfigValues(
            cpuModel: cpuModel,
            cpuFeaturesEnable: featuresEnable,
            cpuFeaturesDisable: featuresDisable,
            cpuCount: cpuCount,
            cpuTopologySockets: topoSockets,
            cpuTopologyCores: topoCores,
            cpuTopologyThreads: topoThreads,
            tcgTBSizeMB: tcgTBSizeMB,
            tcgThreading: tcgThreading,
            icountShift: icountShift,
            memoryMB: memoryMB,
            balloonEnabled: balloon,
            balloonTargetMB: balloonTargetMB,
            memoryPrealloc: prealloc,
            hugepagesMode: hugepagesMode,
            hugepagesSizeMB: hugepagesSizeMB,
            displayDevice: displayDevice,
            displayWidth: displayWidth,
            displayHeight: displayHeight,
            displayRefreshHzCap: refreshHzCap,
            diskInterface: diskInterface,
            diskFormat: diskFormat,
            diskCache: diskCache,
            diskAIO: diskAIO,
            diskDiscard: diskDiscard,
            diskDetectZeroes: diskDetectZeroes,
            diskQueues: diskQueues,
            diskClusterSizeKB: diskClusterSizeKB,
            diskPreallocation: diskPreallocation,
            networkDevice: networkDevice,
            networkMTU: networkMTU,
            networkQueues: networkQueues,
            pointerDevice: pointer,
            ioThreads: ioThreads,
            snapshotResume: snapshotResume,
            snapshotName: snapshotName,
            snapshotInvalidateOn: snapshotInvalidateOn)

        return QTPImportResult(
            packID: pack.id,
            packVersion: pack.version,
            title: pack.title,
            evidenceStatus: pack.evidence.status,
            mode: options.mode,
            utmConfig: utmConfig,
            qemuArguments: argv,
            thermalProfile: thermalProfile,
            driverDeclarations: declarations,
            diagnostics: diagnostics,
            explanation: explanation)
    }
}
