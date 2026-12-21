import AppKit
import DDC
import OpenMonitorCareKit
import Foundation

typealias Target = (index: Int, monitor: Monitor)

/// What one display produced for a command.
struct Outcome: Sendable {
    var lines: [String] = []
    var ok = true
    /// The display was not reachable over DDC/CI, so the command never ran on it.
    var unreachable = false

    static func failed(_ line: String) -> Outcome { Outcome(lines: [line], ok: false) }
}

struct Runner: Sendable {
    let options: Options
    let targets: [Target]
    let cache = SilentDisplayCache()

    static let silentHint = "Turn on DDC/CI in the monitor's menu, or connect it without a hub or adapter."

    // MARK: Plumbing

    /// Runs `body` on every target in parallel (each display has its own I/O queue), after a liveness check,
    /// and prints the results in display order.
    func forEachResponsive(_ body: @escaping @Sendable (Monitor) async -> Outcome) async -> Int32 {
        let results = await withTaskGroup(of: (Int, Outcome).self) { group in
            for target in targets {
                group.addTask {
                    let label = "[\(target.index)] \(target.monitor.name)"
                    if let problem = await gate(target.monitor) {
                        return (target.index, Outcome(lines: ["\(label)  \(problem)"], ok: false, unreachable: true))
                    }
                    var outcome = await body(target.monitor)
                    outcome.lines = outcome.lines.enumerated().map { $0.offset == 0 ? "\(label)  \($0.element)" : "    \($0.element)" }
                    return (target.index, outcome)
                }
            }
            var collected: [(Int, Outcome)] = []
            for await result in group { collected.append(result) }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }
        results.flatMap(\.lines).forEach { print($0) }
        return exitCode(for: results)
    }

    /// Without -d, an unreachable display is reported but does not fail the command, as long as some display
    /// did the work. A display named with -d must succeed.
    func exitCode(for results: [Outcome]) -> Int32 {
        let counted = options.selectors.isEmpty ? results.filter { !$0.unreachable } : results
        guard !counted.isEmpty else { return 1 }
        return counted.allSatisfy(\.ok) ? 0 : 1
    }

    /// nil when the display answers DDC/CI; otherwise a one-line explanation.
    func gate(_ monitor: Monitor) async -> String? {
        if !options.recheck, cache.isKnownSilent(monitor.identifier) {
            return "skipped: did not answer DDC/CI recently (use --recheck)"
        }
        let start = ContinuousClock.now
        let version = await monitor.ping()
        cache.record(monitor.identifier, silent: version == nil)
        if version != nil {
            await monitor.loadProfileFromCapabilities()
            return nil
        }
        return "no DDC/CI reply after \(seconds(since: start)). \(Self.silentHint)"
    }

    func seconds(since start: ContinuousClock.Instant) -> String {
        let d = ContinuousClock.now - start
        return String(format: "%.1fs", Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18)
    }

    // MARK: list

    struct ListEntry: Codable {
        let index: Int
        let name: String
        let id: String
        let main: Bool
        let ddc: Bool
        let mccsVersion: String?
        let profile: String?
    }

    func list(all: [Target]) async -> Int32 {
        let entries = await withTaskGroup(of: ListEntry.self) { group in
            for target in all {
                group.addTask {
                    let version = await target.monitor.ping()
                    cache.record(target.monitor.identifier, silent: version == nil)
                    if version != nil { await target.monitor.loadProfileFromCapabilities() }
                    return ListEntry(
                        index: target.index, name: target.monitor.name, id: target.monitor.identifier,
                        main: target.monitor.display.isMain, ddc: version != nil, mccsVersion: version,
                        profile: target.monitor.profileDescription
                    )
                }
            }
            var collected: [ListEntry] = []
            for await entry in group { collected.append(entry) }
            return collected.sorted { $0.index < $1.index }
        }
        if options.json {
            printJSON(entries)
            return 0
        }
        print(pad("#", 3) + pad("Display", 18) + pad("DDC/CI", 12) + pad("Profile", 16) + "ID")
        for e in entries {
            let name = e.name + (e.main ? " *" : "")
            print(pad("\(e.index)", 3) + pad(name, 18) + pad(e.mccsVersion.map { "v\($0)" } ?? "no reply", 12)
                + pad(e.profile ?? "generic MCCS", 16) + e.id)
        }
        print("* main display")
        if entries.contains(where: { !$0.ddc }) { print("Displays with no reply: \(Self.silentHint)") }
        let others = OtherDDCApps.running()
        if !others.isEmpty {
            let subject = others.count == 1 ? "\(others[0]) is running and also sends" : "\(others.joined(separator: ", ")) are running and also send"
            print("Note: \(subject) DDC/CI commands. If reads fail or values jump, quit \(others.count == 1 ? "it" : "them").")
        }
        return 0
    }

    // MARK: status

    struct StatusEntry: Codable {
        let index: Int
        let name: String
        let id: String
        var ddc: Bool
        var profile: String
        var values: [String: Int] = [:]
        var maximums: [String: Int] = [:]
        var pictureMode: String?
        var errors: [String: String] = [:]
    }

    func status() async -> Int32 {
        if options.json { return await statusJSON() }
        return await forEachResponsive { monitor in
            var lines = ["profile: \(monitor.profileDescription)"]
            var ok = true
            for feature in Feature.allCases where monitor.profile.supports(feature) {
                let label = pad(feature.displayName, 26)
                let note = feature.isExperimental ? "  (experimental)" : ""
                do {
                    switch feature {
                    case .pictureMode:
                        let (raw, mode) = try await monitor.pictureMode()
                        lines.append(label + (mode?.name ?? String(format: "unknown (0x%04X)", raw)))
                    case .mute:
                        let r = try await monitor.read(.mute)
                        lines.append(label + (r.current == MuteValue.muted ? "on" : "off"))
                    default:
                        let r = try await monitor.read(feature)
                        lines.append(label + "\(r.current) / \(r.maximum)" + note)
                    }
                } catch {
                    ok = false
                    lines.append(label + "unavailable (\(error))")
                }
            }
            return Outcome(lines: lines, ok: ok)
        }
    }

    func statusJSON() async -> Int32 {
        let entries = await withTaskGroup(of: StatusEntry.self) { group in
            for target in targets {
                group.addTask {
                    let m = target.monitor
                    var entry = StatusEntry(index: target.index, name: m.name, id: m.identifier, ddc: false,
                                            profile: m.profileDescription)
                    guard await gate(m) == nil else { return entry }
                    entry.ddc = true
                    for feature in Feature.allCases where m.profile.supports(feature) {
                        do {
                            let r = try await m.read(feature)
                            entry.values[feature.rawValue] = Int(r.current)
                            entry.maximums[feature.rawValue] = Int(r.maximum)
                            if feature == .pictureMode { entry.pictureMode = m.profile.mode(value: r.current)?.name }
                        } catch {
                            entry.errors[feature.rawValue] = "\(error)"
                        }
                    }
                    return entry
                }
            }
            var collected: [StatusEntry] = []
            for await entry in group { collected.append(entry) }
            return collected.sorted { $0.index < $1.index }
        }
        printJSON(entries)
        // Same rule as exitCode(for:): without -d, a display that doesn't answer is reported, not a failure.
        let counted = options.selectors.isEmpty ? entries.filter(\.ddc) : entries
        guard !counted.isEmpty else { return 1 }
        return counted.allSatisfy { $0.ddc && $0.errors.isEmpty } ? 0 : 1
    }

    // MARK: numeric features

    func numeric(_ feature: Feature) async -> Int32 {
        let note = feature.isExperimental ? "  (experimental)" : ""
        guard let argument = options.arguments.first else {
            return await forEachResponsive { monitor in
                do {
                    let r = try await monitor.read(feature)
                    return Outcome(lines: ["\(feature.displayName) \(r.current) / \(r.maximum)\(note)"])
                } catch { return .failed("\(error)") }
            }
        }
        guard let spec = ValueSpec(argument) else {
            printError("'\(argument)' is not a number. Use N, +N or -N.")
            return 2
        }
        return await forEachResponsive { monitor in
            do {
                let (before, after) = try await monitor.set(feature, to: spec)
                let change = before.current == after.current ? "unchanged at \(after.current)" : "\(before.current) → \(after.current) (verified)"
                return Outcome(lines: ["\(feature.displayName) \(change)\(note)"])
            } catch { return .failed("\(error)") }
        }
    }

    func mute() async -> Int32 {
        let argument = options.arguments.first?.lowercased()
        guard let argument else {
            return await forEachResponsive { monitor in
                do {
                    let r = try await monitor.read(.mute)
                    return Outcome(lines: ["Mute \(r.current == MuteValue.muted ? "on" : "off")"])
                } catch { return .failed("\(error)") }
            }
        }
        guard ["on", "off", "toggle"].contains(argument) else {
            printError("mute takes on, off or toggle")
            return 2
        }
        return await forEachResponsive { monitor in
            do {
                var target = argument == "on" ? MuteValue.muted : MuteValue.unmuted
                if argument == "toggle" {
                    target = try await monitor.read(.mute).current == MuteValue.muted ? MuteValue.unmuted : MuteValue.muted
                }
                let (_, after) = try await monitor.set(.mute, to: .absolute(Int(target)))
                return Outcome(lines: ["Mute \(after.current == MuteValue.muted ? "on" : "off") (verified)"])
            } catch { return .failed("\(error)") }
        }
    }

    // MARK: picture modes

    func mode() async -> Int32 {
        let requested = options.arguments.joined(separator: " ")
        return await forEachResponsive { monitor in
            do {
                let (raw, current) = try await monitor.pictureMode()
                let currentName = current?.name ?? String(format: "unknown (0x%04X)", raw)
                guard !requested.isEmpty else { return Outcome(lines: ["Picture mode \(currentName)"]) }
                let mode = try await monitor.setPictureMode(named: requested)
                let change = mode.value == raw ? "already \(mode.name)" : "\(currentName) → \(mode.name) (verified)"
                return Outcome(lines: ["Picture mode \(change)"])
            } catch { return .failed("\(error)") }
        }
    }

    func modes() async -> Int32 {
        await forEachResponsive { monitor in
            guard monitor.profile.supports(.pictureMode) else {
                return .failed("no picture-mode profile for this model")
            }
            let current = try? await monitor.pictureMode().raw
            let lines = monitor.profile.pictureModes.map { mode in
                (mode.value == current ? "* " : "  ") + pad(mode.name, 12) + String(format: "0x%04X", mode.value)
            }
            return Outcome(lines: ["picture modes (* = current)"] + lines)
        }
    }

    // MARK: capabilities and raw VCP

    func capabilities() async -> Int32 {
        await forEachResponsive { monitor in
            do {
                let (raw, parsed) = try await monitor.capabilities()
                var lines = [raw]
                if let parsed {
                    let codes = parsed.vcp.keys.sorted().map { String(format: "%02X", $0) }.joined(separator: " ")
                    lines.append("model \(parsed.model ?? "?"), MCCS \(parsed.mccsVersion ?? "?"), \(parsed.vcp.count) VCP codes: \(codes)")
                }
                return Outcome(lines: lines)
            } catch { return .failed("\(error)") }
        }
    }

    func vcp() async -> Int32 {
        guard let sub = options.arguments.first?.lowercased(), ["get", "set"].contains(sub) else {
            printError("use `vcp get CODE…` or `vcp set CODE VALUE`")
            return 2
        }
        let rest = Array(options.arguments.dropFirst())
        if sub == "get" {
            let codes = rest.compactMap(parseByte)
            guard !codes.isEmpty, codes.count == rest.count else {
                printError("vcp get needs hex codes, e.g. `vcp get 10 dc`")
                return 2
            }
            return await forEachResponsive { monitor in
                var lines: [String] = []
                var ok = true
                // Codes in this monitor's profile are known to be real; test the rest for stale echoes.
                let profileCodes = Set(Feature.allCases.filter { monitor.profile.supports($0) }.map(\.vcpCode))
                for code in codes {
                    do {
                        let r = try await monitor.readRaw(code)
                        let name = Feature.forCode(code).map { " \($0.displayName)" } ?? ""
                        var warning = ""
                        if !profileCodes.contains(code), code != 0xDF, await monitor.isStaleEcho(code) {
                            warning = "  (stale echo: this monitor repeats its previous reply for this code; the value is meaningless)"
                        }
                        lines.append(String(format: "0x%02X%@ = %d (max %d)", code, name, r.current, r.maximum) + warning)
                    } catch {
                        ok = false
                        lines.append(String(format: "0x%02X: ", code) + "\(error)")
                    }
                }
                return Outcome(lines: lines, ok: ok)
            }
        }
        guard rest.count == 2, let code = parseByte(rest[0]), let value = parseValue(rest[1]) else {
            printError("vcp set needs a hex code and a value, e.g. `vcp set 10 50` or `vcp set dc 0x0427`")
            return 2
        }
        guard targets.count == 1 else {
            printError("raw writes need exactly one display; pick one with -d")
            return 2
        }
        let unsafe = options.unsafe
        return await forEachResponsive { monitor in
            do {
                let r = try await monitor.writeRaw(code, value: value, allowUnsafe: unsafe)
                return Outcome(lines: [String(format: "0x%02X = %d (verified)", code, r.current)])
            } catch { return .failed("\(error)") }
        }
    }

    func parseByte(_ text: String) -> UInt8? {
        let t = text.lowercased().hasPrefix("0x") ? String(text.dropFirst(2)) : text
        return UInt8(t, radix: 16)
    }

    func parseValue(_ text: String) -> UInt16? {
        text.lowercased().hasPrefix("0x") ? UInt16(text.dropFirst(2), radix: 16) : UInt16(text)
    }
}

func pad(_ s: String, _ width: Int) -> String {
    s.count >= width ? s + " " : s + String(repeating: " ", count: width - s.count)
}

func printJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(value) { print(String(decoding: data, as: UTF8.self)) }
}
