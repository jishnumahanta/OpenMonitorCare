import AppKit
import DDC
import OpenMonitorCareKit
import Foundation

/// The version of the app this tool ships in (`OpenMonitorCare.app/Contents/Helpers/openmonitorcare`), or "dev" for
/// a bare build.
let version: String = {
    guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return "dev" }
    let infoPlist = executable.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    return (NSDictionary(contentsOf: infoPlist)?["CFBundleShortVersionString"] as? String) ?? "dev"
}()

@main
struct OpenMonitorCareCLI {
    static func main() async {
        let code = await run(Array(CommandLine.arguments.dropFirst()))
        exit(code)
    }

    static func run(_ args: [String]) async -> Int32 {
        let options: Options
        do {
            options = try Options.parse(args)
        } catch {
            printError("\(error). Run `openmonitorcare help` for usage.")
            return 2
        }
        if options.version { print("openmonitorcare \(version)"); return 0 }
        guard !options.help, let command = options.command, command != "help" else { print(usage); return 0 }

        let displays = DisplayDiscovery.externalDisplays()
        guard !displays.isEmpty else {
            printError("No external displays with a DDC/CI channel found. (Apple Silicon Macs only.)")
            return 1
        }
        let indexed = Array(displays.enumerated()).map { (index: $0.offset + 1, monitor: Monitor(display: $0.element)) }

        let targets: [(index: Int, monitor: Monitor)]
        do {
            targets = try select(indexed, by: options.selectors)
        } catch {
            printError("\(error)")
            return 2
        }

        let runner = Runner(options: options, targets: targets)
        switch command {
        case "list": return await runner.list(all: indexed)
        case "status": return await runner.status()
        case "brightness": return await runner.numeric(.brightness)
        case "contrast": return await runner.numeric(.contrast)
        case "volume": return await runner.numeric(.volume)
        case "lowblue", "lbl", "low-blue-light": return await runner.numeric(.lowBlueLight)
        case "bi": return await runner.numeric(.brightnessIntelligence)
        case "mute": return await runner.mute()
        case "mode": return await runner.mode()
        case "modes": return await runner.modes()
        case "caps", "capabilities": return await runner.capabilities()
        case "vcp": return await runner.vcp()
        default:
            printError("unknown command '\(command)'. Run `openmonitorcare help` for usage.")
            return 2
        }
    }

    struct SelectionError: Error, CustomStringConvertible {
        let selector: String
        let available: [String]
        var description: String {
            "no display matches '\(selector)'. Available: \(available.joined(separator: ", "))"
        }
    }

    static func select(_ all: [(index: Int, monitor: Monitor)], by selectors: [String]) throws -> [(index: Int, monitor: Monitor)] {
        guard !selectors.isEmpty else { return all }
        var chosen: [(index: Int, monitor: Monitor)] = []
        for selector in selectors {
            let key = selector.lowercased()
            // A small number is a position from `list`; anything else matches name or ID ("2491", "gw2490", a serial).
            let matches = all.filter { entry in
                if let n = Int(selector), all.contains(where: { $0.index == n }) { return entry.index == n }
                return entry.monitor.name.lowercased().contains(key) || entry.monitor.identifier.lowercased().contains(key)
            }
            guard !matches.isEmpty else {
                throw SelectionError(selector: selector, available: all.map { "\($0.index) \($0.monitor.name)" })
            }
            for match in matches where !chosen.contains(where: { $0.index == match.index }) { chosen.append(match) }
        }
        return chosen.sorted { $0.index < $1.index }
    }
}

func printError(_ message: String) {
    FileHandle.standardError.write(Data("openmonitorcare: \(message)\n".utf8))
}
