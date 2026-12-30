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

/// Typed model of a `qtp-pack/1` document (see docs/PACK-FORMAT.md).
///
/// A `.qtp` file is that JSON document. Every config field is optional:
/// absent means "leave the frontend/default value alone". The parser
/// (QTPPackParser) validates the raw JSON first and only builds these
/// types from a pack that passed, so a `QTPPack` value is always
/// structurally valid, in-range, and free of argv-unsafe names.
///
/// Drivers are declared only. There is deliberately no field here that
/// could carry a driver blob, URL, or path: a pack names what the guest
/// needs and where it legitimately comes from, nothing more.

public struct QTPPack: Equatable {
    public let format: String
    public let id: String
    public let version: String
    public let title: String
    public let match: QTPMatch
    public let config: QTPConfig
    public let modes: [String: QTPConfig]
    public let rationale: [String: String]
    public let evidence: QTPEvidence
}

public struct QTPMatch: Equatable {
    public var guestArch: [String]?
    public var guestOSFamily: [String]?
    public var guestWorkload: [String]?
    public var hostChip: [String]?
    public var hostPlatform: [String]?
    public var hostJITAvailable: Bool?
    public var hostThermalClass: [String]?
    public var excludeHostRAMBelowMB: Int?
}

public struct QTPEvidence: Equatable {
    public var status: String // "unmeasured" | "measured"
    public var notes: String?
    public var recordCount: Int
}

public struct QTPConfig: Equatable {
    public var tcg: QTPTCG?
    public var cpu: QTPCPU?
    public var memory: QTPMemory?
    public var display: QTPDisplay?
    public var disk: QTPDisk?
    public var network: QTPNetwork?
    public var input: QTPInput?
    public var io: QTPIO?
    public var snapshot: QTPSnapshot?
    public var drivers: QTPDrivers?
    public var thermal: QTPThermal?
}

public struct QTPTCG: Equatable {
    public var tbSizeMB: Int?
    public var threading: String? // "single" | "multi"
    public var icountShift: Int?
}

public struct QTPCPUTopology: Equatable {
    public var sockets: Int?
    public var cores: Int?
    public var threads: Int?
}

public struct QTPCPU: Equatable {
    public var model: String?
    public var vcpus: Int?
    public var topology: QTPCPUTopology?
    public var featuresEnable: [String]?
    public var featuresDisable: [String]?
}

public struct QTPHugepages: Equatable {
    public var mode: String? // "off" | "prefer" | "require"
    public var sizeMB: Int?
}

public struct QTPMemory: Equatable {
    public var ramMB: Int?
    public var balloon: Bool?
    public var balloonTargetMB: Int?
    public var prealloc: Bool?
    public var hugepages: QTPHugepages?
}

public struct QTPDisplay: Equatable {
    public var device: String?
    public var maxWidth: Int?
    public var maxHeight: Int?
    public var refreshHzCap: Int?
}

public struct QTPDisk: Equatable {
    public var interface: String?
    public var cache: String?
    public var aio: String?
    public var format: String?
    public var clusterSizeKB: Int?
    public var preallocation: String?
    public var discard: String?
    public var detectZeroes: String?
    public var queues: Int?
}

public struct QTPNetwork: Equatable {
    public var device: String?
    public var mtu: Int?
    public var queues: Int?
}

public struct QTPInput: Equatable {
    public var pointer: String?
}

public struct QTPIO: Equatable {
    public var ioThreads: Int?
}

public struct QTPSnapshot: Equatable {
    public var resume: String? // "off" | "prefer" | "require"
    public var name: String?
    public var invalidateOn: [String]?
}

/// One declared driver requirement. Declare-only by construction:
/// name, kind, legitimate source, and a fallback *device* name.
public struct QTPDriverRequirement: Equatable {
    public var name: String
    public var kind: String?
    public var source: String? // guest-bundled | user-supplied | frontend-provided
    public var fallbackDevice: String?
}

public struct QTPDrivers: Equatable {
    public var required: [QTPDriverRequirement]?
}

public struct QTPThermalStep: Equatable {
    public var name: String
    public var vcpusCap: Int?
    public var refreshHzCap: Int?
    public var resolutionScale: Double?
}

public struct QTPThermalCurveEntry: Equatable {
    public var afterSeconds: Double
    public var expectedState: String? // nominal | fair | serious | critical
    public var step: Int
}

public struct QTPThermal: Equatable {
    public var steps: [QTPThermalStep]?
    public var curve: [QTPThermalCurveEntry]?
}
