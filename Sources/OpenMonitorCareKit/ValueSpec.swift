import Foundation

/// A requested value: absolute ("40") or relative ("+10", "-5").
public enum ValueSpec: Equatable, Sendable {
    case absolute(Int)
    case relative(Int)

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("+") || trimmed.hasPrefix("-") {
            guard let delta = Int(trimmed) else { return nil }
            self = .relative(delta)
        } else {
            guard let value = Int(trimmed), value >= 0 else { return nil }
            self = .absolute(value)
        }
    }

    /// Resolves against the current value, clamped to 0…maximum.
    public func resolve(current: Int, maximum: Int) -> Int {
        let target = switch self {
        case let .absolute(v): v
        case let .relative(d): current + d
        }
        return min(max(target, 0), maximum)
    }
}
