import Foundation

/// Parsed command line. Hand-rolled to keep the tool dependency-free.
struct Options: Equatable {
    var command: String?
    var arguments: [String] = []
    var selectors: [String] = []
    var json = false
    var recheck = false
    var unsafe = false
    var help = false
    var version = false

    enum ParseError: Error, CustomStringConvertible, Equatable {
        case missingValue(String)
        case unknownOption(String)

        var description: String {
            switch self {
            case let .missingValue(flag): "\(flag) needs a value"
            case let .unknownOption(flag): "unknown option \(flag)"
            }
        }
    }

    static func parse(_ args: [String]) throws -> Options {
        var options = Options()
        var positionals: [String] = []
        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "-d", "--display":
                guard i + 1 < args.count else { throw ParseError.missingValue(arg) }
                options.selectors.append(args[i + 1])
                i += 1
            case "--json": options.json = true
            case "--recheck": options.recheck = true
            case "--unsafe": options.unsafe = true
            case "-h", "--help": options.help = true
            case "-V", "--version": options.version = true
            default:
                // "-10" is a relative value, not a flag.
                if arg.hasPrefix("-"), Int(arg) == nil { throw ParseError.unknownOption(arg) }
                positionals.append(arg)
            }
            i += 1
        }
        options.command = positionals.first?.lowercased()
        options.arguments = Array(positionals.dropFirst())
        return options
    }
}

let usage = """
openmonitorcare: control BenQ (and other DDC/CI) monitors on Apple Silicon Macs

USAGE
  openmonitorcare <command> [arguments] [-d DISPLAY]… [--json] [--recheck]

COMMANDS
  list                         Displays, DDC/CI status and model profile
  status                       Every supported value on each display
  brightness [N|+N|-N]         Show or set brightness
  contrast   [N|+N|-N]         Show or set contrast
  volume     [N|+N|-N]         Show or set speaker volume
  mute       [on|off|toggle]   Show or set mute
  mode       [NAME]            Show or set picture mode (e.g. ePaper, care, coding, cinema)
  modes                        List picture modes for each display
  lowblue    [LEVEL]           Show or set Low Blue Light level (experimental)
  bi         [VALUE]           Show or set Brightness Intelligence, GW2490 only (experimental)
  caps                         Print the monitor's MCCS capabilities string
  vcp get CODE…                Read raw VCP codes (hex, e.g. 10 dc 0x19)
  vcp set CODE VALUE           Write a raw VCP code with read-back (protected codes need --unsafe)

OPTIONS
  -d, --display SEL   Target a display by number (from `list`), name fragment, or serial. Repeatable.
                      Without it, commands apply to every display that answers DDC/CI.
  --json              Machine-readable output (list, status)
  --recheck           Probe displays that recently ignored DDC/CI instead of skipping them
  --unsafe            Allow writing protected codes (input, power, OSD lock, factory reset)
  -h, --help          Show this help
  -V, --version       Show version

EXAMPLES
  openmonitorcare brightness +10
  openmonitorcare mode epaper -d gw2491p
  openmonitorcare status --json
"""
