import Foundation

/// Parser for the MCCS capabilities string, e.g.
/// `(prot(monitor)type(lcd)model(GW2491P)cmds(01 02 03)vcp(10 12 60(0F 11) DC(00 32))mccs_ver(2.2))`.
///
/// Real panels are sloppy: spaces before value lists (`81 (00 01 02)`), no space after them (`AA(01 02 03)C1`),
/// trailing NULs. The parser is tolerant of all of that.
public struct MCCSCapabilities: Equatable, Sendable {
    /// Raw top-level fields: "prot", "type", "model", "cmds", "vcp", "mccs_ver", …
    public let fields: [String: String]
    /// VCP code → allowed values (empty for continuous controls).
    public let vcp: [UInt8: [UInt8]]

    public var model: String? { fields["model"] }
    public var mccsVersion: String? { fields["mccs_ver"] }
    public var commands: [UInt8] { Self.hexBytes(fields["cmds"] ?? "") }

    public func supports(_ code: UInt8) -> Bool { vcp[code] != nil }

    public static func parse(_ raw: String) -> MCCSCapabilities? {
        let text = Array(raw.unicodeScalars.filter { $0 != "\0" })
        guard let open = text.firstIndex(of: "(") else { return nil }
        var fields: [String: String] = [:]
        var i = open + 1
        while i < text.count {
            // key
            while i < text.count, text[i] == " " { i += 1 }
            let keyStart = i
            while i < text.count, text[i] != "(", text[i] != ")" { i += 1 }
            guard i < text.count, text[i] == "(" else { break }
            let key = String(String.UnicodeScalarView(text[keyStart..<i])).trimmingCharacters(in: .whitespaces).lowercased()
            // balanced value
            var depth = 1
            let valueStart = i + 1
            i += 1
            while i < text.count, depth > 0 {
                if text[i] == "(" { depth += 1 } else if text[i] == ")" { depth -= 1 }
                i += 1
            }
            let valueEnd = depth == 0 ? i - 1 : i
            if !key.isEmpty {
                fields[key] = String(String.UnicodeScalarView(text[valueStart..<valueEnd]))
            }
        }
        guard !fields.isEmpty else { return nil }
        return MCCSCapabilities(fields: fields, vcp: parseVCP(fields["vcp"] ?? ""))
    }

    static func parseVCP(_ body: String) -> [UInt8: [UInt8]] {
        let chars = Array(body.unicodeScalars)
        var result: [UInt8: [UInt8]] = [:]
        var lastCode: UInt8?
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "(" {
                // Value list belongs to the code just read.
                var depth = 1
                var j = i + 1
                while j < chars.count, depth > 0 {
                    if chars[j] == "(" { depth += 1 } else if chars[j] == ")" { depth -= 1 }
                    j += 1
                }
                if let code = lastCode {
                    let inner = String(String.UnicodeScalarView(chars[(i + 1)..<max(i + 1, j - 1)]))
                    result[code] = hexBytes(inner)
                }
                i = j
            } else if c.properties.isASCIIHexDigit, i + 1 < chars.count, chars[i + 1].properties.isASCIIHexDigit {
                let code = UInt8(String(String.UnicodeScalarView(chars[i...(i + 1)])), radix: 16)!
                result[code] = result[code] ?? []
                lastCode = code
                i += 2
            } else {
                i += 1
            }
        }
        return result
    }

    static func hexBytes(_ s: String) -> [UInt8] {
        s.split(whereSeparator: { $0 == " " || $0 == "(" || $0 == ")" })
            .compactMap { UInt8($0, radix: 16) }
    }
}
