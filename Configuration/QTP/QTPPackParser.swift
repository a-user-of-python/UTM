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

/// Import failure. Carries *every* problem found, each prefixed with
/// its dotted path in the pack (e.g. `pack.config.cpu.vcpus: ...`),
/// so a pack author can fix a file in one pass instead of playing
/// whack-a-mole with a fail-fast decoder.
public enum QTPImportError: Error, CustomStringConvertible {
    case invalid([String])

    public var errors: [String] {
        switch self {
        case .invalid(let errors): return errors
        }
    }

    public var description: String {
        errors.joined(separator: "; ")
    }
}

/// Parser + validator for `.qtp` packs (`qtp-pack/1` JSON).
///
/// Validation mirrors schema/qtp-pack.schema.json (required keys,
/// unknown keys rejected, enums, ranges) plus the safety rules a
/// frontend importer needs beyond the schema:
/// - device/model/feature names must be plain tokens, so a pack
///   cannot smuggle extra QEMU options through a comma or `=`;
/// - drivers are declare-only: blob/url/path/download keys are
///   rejected with a specific error, never fetched or bundled;
/// - topology must multiply to the vCPU count;
/// - a feature may not be both enabled and disabled.
///
/// The Python mirror in utm-import/python_mirror implements the same
/// rules for hosts without a Swift toolchain; the two are kept in
/// agreement by the shared test expectations.
public enum QTPPackParser {
    public static let format = "qtp-pack/1"

    public static func parse(_ data: Data) throws -> QTPPack {
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw QTPImportError.invalid(
                ["pack: invalid JSON (\(error.localizedDescription))"])
        }
        guard let root = raw as? [String: Any] else {
            throw QTPImportError.invalid(["pack: must be a JSON object"])
        }
        let validator = Validator()
        let pack = validator.validatePack(root)
        if !validator.errors.isEmpty {
            throw QTPImportError.invalid(validator.errors)
        }
        // validatePack only returns nil alongside recorded errors.
        guard let pack = pack else {
            throw QTPImportError.invalid(["pack: invalid"])
        }
        return pack
    }

    public static func parse(json: String) throws -> QTPPack {
        try parse(Data(json.utf8))
    }
}

// MARK: - Validator

private final class Validator {
    var errors: [String] = []

    // MARK: raw value helpers

    func object(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    func isNull(_ value: Any?) -> Bool {
        value == nil || value is NSNull
    }

    /// JSONSerialization represents booleans as NSNumber with objCType
    /// "c" on Apple platforms; plain numbers use integer/double types.
    /// Checking this first stops `true` being accepted as `1` and
    /// vice versa.
    func boolValue(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber else { return nil }
        guard String(cString: number.objCType) == "c" else { return nil }
        return number.boolValue
    }

    func intValue(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              boolValue(value) == nil else { return nil }
        let double = number.doubleValue
        guard double == double.rounded(),
              double >= Double(Int.min), double <= Double(Int.max)
        else { return nil }
        return number.intValue
    }

    func doubleValue(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber,
              boolValue(value) == nil else { return nil }
        return number.doubleValue
    }

    func checkUnknown(_ dict: [String: Any], _ allowed: Set<String>,
                      _ path: String) {
        for key in dict.keys.sorted() where !allowed.contains(key) {
            errors.append("\(path).\(key): unknown key")
        }
    }

    func isSafeToken(_ value: String) -> Bool {
        guard let first = value.unicodeScalars.first,
              isASCIIAlphanumeric(first) else { return false }
        return value.unicodeScalars.allSatisfy {
            isASCIIAlphanumeric($0) || "._+-".unicodeScalars.contains($0)
        }
    }

    func isASCIIAlphanumeric(_ scalar: UnicodeScalar) -> Bool {
        (48...57).contains(scalar.value)      // 0-9
            || (65...90).contains(scalar.value)   // A-Z
            || (97...122).contains(scalar.value)  // a-z
    }

    // MARK: field helpers (record an error, return nil on any problem)

    func optInt(_ dict: [String: Any], _ key: String, _ path: String,
                min: Int? = nil, max: Int? = nil,
                nullable: Bool = false) -> Int? {
        guard let raw = dict[key] else { return nil }
        if raw is NSNull {
            if !nullable {
                errors.append("\(path).\(key): must be an integer")
            }
            return nil
        }
        guard let value = intValue(raw) else {
            errors.append("\(path).\(key): must be an integer")
            return nil
        }
        if let min = min, value < min {
            errors.append("\(path).\(key): must be >= \(min) (got \(value))")
        }
        if let max = max, value > max {
            errors.append("\(path).\(key): must be <= \(max) (got \(value))")
        }
        return value
    }

    func optBool(_ dict: [String: Any], _ key: String,
                 _ path: String) -> Bool? {
        guard let raw = dict[key] else { return nil }
        guard let value = boolValue(raw) else {
            errors.append("\(path).\(key): must be a boolean")
            return nil
        }
        return value
    }

    func optEnum(_ dict: [String: Any], _ key: String, _ path: String,
                 _ allowed: Set<String>) -> String? {
        guard let raw = dict[key] else { return nil }
        guard let value = raw as? String, allowed.contains(value) else {
            errors.append(
                "\(path).\(key): must be one of "
                    + "\(allowed.sorted()) (got \(String(describing: raw)))")
            return nil
        }
        return value
    }

    func optToken(_ dict: [String: Any], _ key: String,
                  _ path: String) -> String? {
        guard let raw = dict[key] else { return nil }
        guard let value = raw as? String, isSafeToken(value) else {
            errors.append(
                "\(path).\(key): must be a plain name "
                    + "([A-Za-z0-9._+-], no commas/equals/spaces); "
                    + "got \(String(describing: raw))")
            return nil
        }
        return value
    }

    func optStringList(_ dict: [String: Any], _ key: String,
                       _ path: String, tokens: Bool = false,
                       allowed: Set<String>? = nil) -> [String]? {
        guard let raw = dict[key] else { return nil }
        guard let list = raw as? [Any] else {
            errors.append(
                "\(path).\(key): must be a list of non-empty strings")
            return nil
        }
        var out: [String] = []
        for item in list {
            guard let value = item as? String, !value.isEmpty else {
                errors.append(
                    "\(path).\(key): must be a list of non-empty strings")
                return nil
            }
            if tokens && !isSafeToken(value) {
                errors.append("\(path).\(key): unsafe name '\(value)'")
            }
            if let allowed = allowed, !allowed.contains(value) {
                errors.append(
                    "\(path).\(key): '\(value)' not in \(allowed.sorted())")
            }
            out.append(value)
        }
        return out
    }

    func section(_ config: [String: Any], _ key: String,
                 _ allowed: Set<String>, _ path: String)
        -> [String: Any]? {
        guard let raw = config[key] else { return nil }
        guard let dict = object(raw) else {
            errors.append("\(path).\(key): must be an object")
            return nil
        }
        checkUnknown(dict, allowed, "\(path).\(key)")
        return dict
    }

    // MARK: config

    func validateConfig(_ raw: Any, _ path: String) -> QTPConfig {
        var config = QTPConfig()
        guard let dict = object(raw) else {
            errors.append("\(path): must be an object")
            return config
        }
        checkUnknown(dict, ["tcg", "cpu", "memory", "display", "disk",
                            "network", "input", "io", "snapshot",
                            "drivers", "thermal"], path)

        if let sec = section(dict, "tcg",
                             ["tb_size_mb", "threading", "icount_shift"],
                             path) {
            var tcg = QTPTCG()
            tcg.tbSizeMB = optInt(sec, "tb_size_mb", "\(path).tcg",
                                  min: 1, max: 4096)
            tcg.threading = optEnum(sec, "threading", "\(path).tcg",
                                    ["single", "multi"])
            tcg.icountShift = optInt(sec, "icount_shift", "\(path).tcg",
                                     min: 0, max: 20, nullable: true)
            config.tcg = tcg
        }

        if let sec = section(dict, "cpu",
                             ["model", "vcpus", "topology",
                              "features_enable", "features_disable"],
                             path) {
            var cpu = QTPCPU()
            cpu.model = optToken(sec, "model", "\(path).cpu")
            cpu.vcpus = optInt(sec, "vcpus", "\(path).cpu",
                               min: 1, max: 256)
            cpu.featuresEnable = optStringList(
                sec, "features_enable", "\(path).cpu", tokens: true)
            cpu.featuresDisable = optStringList(
                sec, "features_disable", "\(path).cpu", tokens: true)
            let both = Set(cpu.featuresEnable ?? [])
                .intersection(cpu.featuresDisable ?? []).sorted()
            if !both.isEmpty {
                errors.append(
                    "\(path).cpu: feature(s) both enabled and disabled: "
                        + both.joined(separator: ", "))
            }
            if let topoRaw = sec["topology"] {
                let tpath = "\(path).cpu.topology"
                if let topo = object(topoRaw) {
                    checkUnknown(topo, ["sockets", "cores", "threads"],
                                 tpath)
                    var topology = QTPCPUTopology()
                    topology.sockets = optInt(topo, "sockets", tpath,
                                              min: 1)
                    topology.cores = optInt(topo, "cores", tpath, min: 1)
                    topology.threads = optInt(topo, "threads", tpath,
                                              min: 1)
                    cpu.topology = topology
                    if let vcpus = cpu.vcpus,
                       let sockets = topology.sockets,
                       let cores = topology.cores,
                       let threads = topology.threads,
                       sockets * cores * threads != vcpus {
                        errors.append(
                            "\(tpath): sockets*cores*threads "
                                + "(\(sockets * cores * threads)) "
                                + "!= cpu.vcpus (\(vcpus))")
                    }
                } else {
                    errors.append("\(tpath): must be an object")
                }
            }
            config.cpu = cpu
        }

        if let sec = section(dict, "memory",
                             ["ram_mb", "balloon", "balloon_target_mb",
                              "prealloc", "hugepages"], path) {
            var memory = QTPMemory()
            memory.ramMB = optInt(sec, "ram_mb", "\(path).memory",
                                  min: 16)
            memory.balloon = optBool(sec, "balloon", "\(path).memory")
            memory.balloonTargetMB = optInt(
                sec, "balloon_target_mb", "\(path).memory",
                min: 16, nullable: true)
            memory.prealloc = optBool(sec, "prealloc", "\(path).memory")
            if let hugeRaw = sec["hugepages"] {
                let hpath = "\(path).memory.hugepages"
                if let huge = object(hugeRaw) {
                    checkUnknown(huge, ["mode", "size_mb"], hpath)
                    var hugepages = QTPHugepages()
                    hugepages.mode = optEnum(
                        huge, "mode", hpath, ["off", "prefer", "require"])
                    hugepages.sizeMB = optInt(
                        huge, "size_mb", hpath, min: 1, nullable: true)
                    memory.hugepages = hugepages
                } else {
                    errors.append("\(hpath): must be an object")
                }
            }
            config.memory = memory
        }

        if let sec = section(dict, "display",
                             ["device", "max_width", "max_height",
                              "refresh_hz_cap"], path) {
            var display = QTPDisplay()
            display.device = optToken(sec, "device", "\(path).display")
            display.maxWidth = optInt(sec, "max_width",
                                      "\(path).display", min: 320)
            display.maxHeight = optInt(sec, "max_height",
                                       "\(path).display", min: 200)
            display.refreshHzCap = optInt(
                sec, "refresh_hz_cap", "\(path).display",
                min: 1, max: 240, nullable: true)
            config.display = display
        }

        if let sec = section(dict, "disk",
                             ["interface", "cache", "aio", "format",
                              "cluster_size_kb", "preallocation",
                              "discard", "detect_zeroes", "queues"],
                             path) {
            var disk = QTPDisk()
            disk.interface = optToken(sec, "interface", "\(path).disk")
            disk.cache = optEnum(sec, "cache", "\(path).disk",
                                 ["none", "writeback", "writethrough",
                                  "directsync", "unsafe"])
            disk.aio = optEnum(sec, "aio", "\(path).disk",
                               ["native", "threads", "io_uring"])
            disk.format = optEnum(sec, "format", "\(path).disk",
                                  ["qcow2", "raw"])
            disk.clusterSizeKB = optInt(
                sec, "cluster_size_kb", "\(path).disk",
                min: 4, max: 2048, nullable: true)
            disk.preallocation = optEnum(
                sec, "preallocation", "\(path).disk",
                ["off", "metadata", "falloc", "full"])
            disk.discard = optEnum(sec, "discard", "\(path).disk",
                                   ["ignore", "unmap"])
            disk.detectZeroes = optEnum(sec, "detect_zeroes",
                                        "\(path).disk",
                                        ["off", "on", "unmap"])
            disk.queues = optInt(sec, "queues", "\(path).disk",
                                 min: 1, max: 64)
            config.disk = disk
        }

        if let sec = section(dict, "network",
                             ["device", "mtu", "queues"], path) {
            var network = QTPNetwork()
            network.device = optToken(sec, "device", "\(path).network")
            network.mtu = optInt(sec, "mtu", "\(path).network",
                                 min: 576, max: 9000, nullable: true)
            network.queues = optInt(sec, "queues", "\(path).network",
                                    min: 1, max: 64)
            config.network = network
        }

        if let sec = section(dict, "input", ["pointer"], path) {
            var input = QTPInput()
            input.pointer = optToken(sec, "pointer", "\(path).input")
            config.input = input
        }

        if let sec = section(dict, "io", ["iothreads"], path) {
            var io = QTPIO()
            io.ioThreads = optInt(sec, "iothreads", "\(path).io",
                                  min: 0, max: 64)
            config.io = io
        }

        if let sec = section(dict, "snapshot",
                             ["resume", "name", "invalidate_on"], path) {
            var snapshot = QTPSnapshot()
            snapshot.resume = optEnum(sec, "resume", "\(path).snapshot",
                                      ["off", "prefer", "require"])
            if !isNull(sec["name"]) {
                snapshot.name = optToken(sec, "name", "\(path).snapshot")
            }
            snapshot.invalidateOn = optStringList(
                sec, "invalidate_on", "\(path).snapshot",
                allowed: ["image-change", "config-change", "host-change"])
            config.snapshot = snapshot
        }

        if let sec = section(dict, "drivers", ["required"], path) {
            config.drivers = validateDrivers(sec, path)
        }

        if let sec = section(dict, "thermal", ["steps", "curve"], path) {
            config.thermal = validateThermal(sec, path)
        }

        return config
    }

    func validateDrivers(_ sec: [String: Any],
                         _ path: String) -> QTPDrivers {
        var drivers = QTPDrivers()
        guard let raw = sec["required"] else { return drivers }
        let dpath = "\(path).drivers.required"
        guard let list = raw as? [Any] else {
            errors.append("\(dpath): must be a list")
            return drivers
        }
        let forbidden: Set<String> = ["blob", "url", "path", "download",
                                      "data", "checksum", "sha256"]
        var required: [QTPDriverRequirement] = []
        for (index, item) in list.enumerated() {
            let rpath = "\(dpath)[\(index)]"
            guard let req = object(item) else {
                errors.append("\(rpath): must be an object")
                continue
            }
            for key in req.keys.sorted() where forbidden.contains(key) {
                errors.append(
                    "\(rpath).\(key): packs declare drivers, they never "
                        + "bundle or fetch them (declare-only)")
            }
            checkUnknown(req, Set(["name", "kind", "source",
                                   "fallback_device"]).union(forbidden),
                         rpath)
            var entry = QTPDriverRequirement(name: "")
            if let name = optToken(req, "name", rpath) {
                entry.name = name
            } else if req["name"] == nil {
                errors.append("\(rpath).name: required")
            }
            entry.kind = optEnum(req, "kind", rpath,
                                 ["virtio-net", "virtio-blk", "virtio-gpu",
                                  "balloon", "other"])
            entry.source = optEnum(req, "source", rpath,
                                   ["guest-bundled", "user-supplied",
                                    "frontend-provided"])
            if req["fallback_device"] != nil {
                entry.fallbackDevice = optToken(req, "fallback_device",
                                                rpath)
            }
            required.append(entry)
        }
        drivers.required = required
        return drivers
    }

    func validateThermal(_ sec: [String: Any],
                         _ path: String) -> QTPThermal {
        var thermal = QTPThermal()
        var stepCount = 0
        if let raw = sec["steps"] {
            let spath = "\(path).thermal.steps"
            if let list = raw as? [Any], !list.isEmpty {
                var steps: [QTPThermalStep] = []
                for (index, item) in list.enumerated() {
                    let stpath = "\(spath)[\(index)]"
                    guard let step = object(item) else {
                        errors.append("\(stpath): must be an object")
                        continue
                    }
                    checkUnknown(step, ["name", "vcpus_cap",
                                        "refresh_hz_cap",
                                        "resolution_scale"], stpath)
                    var entry = QTPThermalStep(name: "")
                    if let name = step["name"] as? String, !name.isEmpty {
                        entry.name = name
                    } else {
                        errors.append("\(stpath).name: required")
                    }
                    entry.vcpusCap = optInt(step, "vcpus_cap", stpath,
                                            min: 1, nullable: true)
                    entry.refreshHzCap = optInt(
                        step, "refresh_hz_cap", stpath,
                        min: 1, nullable: true)
                    if let scaleRaw = step["resolution_scale"] {
                        if let scale = doubleValue(scaleRaw),
                           (0.1...1.0).contains(scale) {
                            entry.resolutionScale = scale
                        } else {
                            errors.append(
                                "\(stpath).resolution_scale: "
                                    + "must be 0.1..1.0")
                        }
                    }
                    steps.append(entry)
                }
                thermal.steps = steps
                stepCount = steps.count
            } else {
                errors.append("\(spath): must be a non-empty list")
            }
        }
        if let raw = sec["curve"] {
            let cpath = "\(path).thermal.curve"
            if let list = raw as? [Any] {
                if !list.isEmpty && stepCount == 0 {
                    errors.append(
                        "\(cpath): curve declared without thermal.steps")
                }
                var curve: [QTPThermalCurveEntry] = []
                for (index, item) in list.enumerated() {
                    let epath = "\(cpath)[\(index)]"
                    guard let entry = object(item) else {
                        errors.append("\(epath): must be an object")
                        continue
                    }
                    checkUnknown(entry, ["after_seconds", "expected_state",
                                         "step"], epath)
                    var after = 0.0
                    if let afterRaw = entry["after_seconds"] {
                        if let value = doubleValue(afterRaw), value >= 0 {
                            after = value
                        } else {
                            errors.append(
                                "\(epath).after_seconds: must be >= 0")
                        }
                    } else {
                        errors.append("\(epath).after_seconds: required")
                    }
                    var step = 0
                    if entry["step"] != nil {
                        if let value = optInt(entry, "step", epath,
                                              min: 0) {
                            step = value
                            if stepCount > 0 && value >= stepCount {
                                errors.append(
                                    "\(epath).step: \(value) beyond "
                                        + "thermal.steps "
                                        + "(\(stepCount) steps)")
                            }
                        }
                    } else {
                        errors.append("\(epath).step: required")
                    }
                    let state = optEnum(entry, "expected_state", epath,
                                        ["nominal", "fair", "serious",
                                         "critical"])
                    curve.append(QTPThermalCurveEntry(
                        afterSeconds: after, expectedState: state,
                        step: step))
                }
                thermal.curve = curve
            } else {
                errors.append("\(cpath): must be a list")
            }
        }
        return thermal
    }

    // MARK: whole pack

    func validatePack(_ root: [String: Any]) -> QTPPack? {
        checkUnknown(root, ["format", "id", "version", "title", "match",
                            "config", "modes", "rationale", "evidence"],
                     "pack")
        for key in ["format", "id", "version", "title", "match",
                    "config", "evidence"] where root[key] == nil {
            errors.append("pack.\(key): required")
        }
        let format = root["format"] as? String ?? ""
        if root["format"] != nil && format != QTPPackParser.format {
            errors.append(
                "pack.format: must be '\(QTPPackParser.format)' "
                    + "(got '\(format)')")
        }
        let id = root["id"] as? String ?? ""
        if root["id"] != nil && !isValidID(id) {
            errors.append("pack.id: must match ^[a-z0-9][a-z0-9_-]*$")
        }
        let version = root["version"] as? String ?? ""
        if root["version"] != nil && !isValidVersion(version) {
            errors.append("pack.version: must be semver X.Y.Z")
        }
        let title = root["title"] as? String ?? ""
        if root["title"] != nil && title.isEmpty {
            errors.append("pack.title: must be a non-empty string")
        }

        let match = validateMatch(root["match"])
        let config = root["config"].map {
            validateConfig($0, "pack.config")
        } ?? QTPConfig()

        var modes: [String: QTPConfig] = [:]
        if let modesRaw = root["modes"] {
            if let modesDict = object(modesRaw) {
                for name in modesDict.keys.sorted() {
                    if !isSafeToken(name) {
                        errors.append(
                            "pack.modes: unsafe mode name '\(name)'")
                    }
                    if let variant = modesDict[name] {
                        modes[name] = validateConfig(
                            variant, "pack.modes.\(name)")
                    }
                }
            } else {
                errors.append("pack.modes: must be an object")
            }
        }

        var rationale: [String: String] = [:]
        if let rationaleRaw = root["rationale"] {
            if let dict = object(rationaleRaw),
               dict.values.allSatisfy({ $0 is String }) {
                for (key, value) in dict {
                    rationale[key] = value as? String
                }
            } else {
                errors.append(
                    "pack.rationale: must map dotted paths to strings")
            }
        }

        let evidence = validateEvidence(root["evidence"])

        guard errors.isEmpty else { return nil }
        return QTPPack(format: format, id: id, version: version,
                       title: title, match: match, config: config,
                       modes: modes, rationale: rationale,
                       evidence: evidence)
    }

    func isValidID(_ id: String) -> Bool {
        guard let first = id.unicodeScalars.first,
              (97...122).contains(first.value)
                || (48...57).contains(first.value) else { return false }
        return id.unicodeScalars.allSatisfy {
            (97...122).contains($0.value) || (48...57).contains($0.value)
                || $0.value == 95 || $0.value == 45 // "_" and "-"
        }
    }

    func isValidVersion(_ version: String) -> Bool {
        let parts = version.split(separator: ".",
                                  omittingEmptySubsequences: false)
        return parts.count == 3
            && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    func validateMatch(_ raw: Any?) -> QTPMatch {
        var match = QTPMatch()
        guard let raw = raw else { return match }
        guard let dict = object(raw) else {
            errors.append("pack.match: must be an object")
            return match
        }
        checkUnknown(dict, ["guest", "host", "exclude"], "pack.match")
        if let guestRaw = dict["guest"] {
            if let guest = object(guestRaw) {
                checkUnknown(guest, ["arch", "os_family", "workload"],
                             "pack.match.guest")
                match.guestArch = optStringList(
                    guest, "arch", "pack.match.guest")
                match.guestOSFamily = optStringList(
                    guest, "os_family", "pack.match.guest")
                match.guestWorkload = optStringList(
                    guest, "workload", "pack.match.guest")
            } else {
                errors.append("pack.match.guest: must be an object")
            }
        }
        if let hostRaw = dict["host"] {
            if let host = object(hostRaw) {
                checkUnknown(host, ["chip", "platform", "jit_available",
                                    "thermal_class"], "pack.match.host")
                match.hostChip = optStringList(
                    host, "chip", "pack.match.host")
                match.hostPlatform = optStringList(
                    host, "platform", "pack.match.host")
                match.hostThermalClass = optStringList(
                    host, "thermal_class", "pack.match.host")
                match.hostJITAvailable = optBool(
                    host, "jit_available", "pack.match.host")
            } else {
                errors.append("pack.match.host: must be an object")
            }
        }
        if let excludeRaw = dict["exclude"] {
            if let exclude = object(excludeRaw) {
                checkUnknown(exclude, ["host"], "pack.match.exclude")
                if let hostRaw = exclude["host"] {
                    if let host = object(hostRaw) {
                        checkUnknown(host, ["ram_mb_below"],
                                     "pack.match.exclude.host")
                        match.excludeHostRAMBelowMB = optInt(
                            host, "ram_mb_below",
                            "pack.match.exclude.host", min: 0)
                    } else {
                        errors.append(
                            "pack.match.exclude.host: must be an object")
                    }
                }
            } else {
                errors.append("pack.match.exclude: must be an object")
            }
        }
        return match
    }

    func validateEvidence(_ raw: Any?) -> QTPEvidence {
        var evidence = QTPEvidence(status: "", notes: nil, recordCount: 0)
        guard let raw = raw else { return evidence }
        guard let dict = object(raw) else {
            errors.append("pack.evidence: must be an object")
            return evidence
        }
        checkUnknown(dict, ["status", "notes", "records"], "pack.evidence")
        if dict["status"] == nil {
            errors.append("pack.evidence.status: required")
        } else {
            evidence.status = optEnum(
                dict, "status", "pack.evidence",
                ["unmeasured", "measured"]) ?? ""
        }
        if let notesRaw = dict["notes"] {
            if let notes = notesRaw as? String {
                evidence.notes = notes
            } else {
                errors.append("pack.evidence.notes: must be a string")
            }
        }
        if let recordsRaw = dict["records"] {
            if let records = recordsRaw as? [Any] {
                evidence.recordCount = records.count
                for (index, item) in records.enumerated() {
                    let rpath = "pack.evidence.records[\(index)]"
                    guard let record = object(item) else {
                        errors.append("\(rpath): must be an object")
                        continue
                    }
                    checkUnknown(record, ["date", "host", "guest",
                                          "method", "baseline", "pack"],
                                 rpath)
                    for key in ["date", "host", "guest", "method",
                                "baseline", "pack"]
                    where record[key] == nil {
                        errors.append("\(rpath).\(key): required")
                    }
                    for key in ["date", "host", "guest", "method"]
                    where record[key] != nil
                        && !(record[key] is String) {
                        errors.append("\(rpath).\(key): must be a string")
                    }
                    for key in ["baseline", "pack"]
                    where record[key] != nil
                        && object(record[key]) == nil {
                        errors.append("\(rpath).\(key): must be an object")
                    }
                }
            } else {
                errors.append("pack.evidence.records: must be a list")
            }
        }
        if evidence.status == "measured" && evidence.recordCount == 0 {
            errors.append(
                "pack.evidence.records: measured evidence requires "
                    + "records")
        }
        return evidence
    }
}
