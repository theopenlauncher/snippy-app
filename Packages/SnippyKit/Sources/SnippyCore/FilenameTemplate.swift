// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Renders file names from a template such as `Snippy %Y-%m-%d at %H.%M.%S`.
///
/// Tokens follow `strftime` conventions where one exists, plus `%t` (a short, alphabetic,
/// chronologically sortable timecode) and `%n` (the name of the frontmost app at capture time).
public struct FilenameTemplate: Sendable, Equatable {

    public struct Token: Sendable, Equatable, Identifiable {
        public let code: Character
        public let summary: String
        public var id: Character { code }
        public var placeholder: String { "%\(code)" }
    }

    /// Every supported token, in the order shown in Settings.
    public static let tokens: [Token] = [
        Token(code: "Y", summary: "Year (2026)"),
        Token(code: "y", summary: "Year, two digits (26)"),
        Token(code: "m", summary: "Month (01–12)"),
        Token(code: "b", summary: "Month, short name (Nov)"),
        Token(code: "B", summary: "Month, full name (November)"),
        Token(code: "d", summary: "Day of month (01–31)"),
        Token(code: "j", summary: "Day of year (001–366)"),
        Token(code: "A", summary: "Weekday (Saturday)"),
        Token(code: "a", summary: "Weekday, short (Sat)"),
        Token(code: "W", summary: "ISO week number (01–53)"),
        Token(code: "Q", summary: "Quarter (1–4)"),
        Token(code: "H", summary: "Hour, 24-hour (00–23)"),
        Token(code: "I", summary: "Hour, 12-hour (01–12)"),
        Token(code: "p", summary: "AM / PM"),
        Token(code: "M", summary: "Minute (00–59)"),
        Token(code: "S", summary: "Second (00–59)"),
        Token(code: "t", summary: "Timecode — short letters that sort by time"),
        Token(code: "n", summary: "Name of the app in front"),
    ]

    public static let defaultPattern = "Snippy %Y-%m-%d at %H.%M.%S"

    public var pattern: String

    public init(_ pattern: String = FilenameTemplate.defaultPattern) {
        self.pattern = pattern
    }

    /// Renders the template.
    /// - Parameters:
    ///   - date: Capture date.
    ///   - appName: Frontmost application name for `%n`; omitted tokens render as "Screen".
    ///   - calendar: Calendar (its time zone is used). Injected for deterministic tests.
    ///   - locale: Locale for month and weekday names.
    public func render(date: Date,
                       appName: String? = nil,
                       calendar: Calendar = .current,
                       locale: Locale = .current) -> String {
        var output = ""
        var iterator = pattern.makeIterator()
        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second, .weekday], from: date)

        func names(_ format: String) -> String {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = locale
            formatter.dateFormat = format
            return formatter.string(from: date)
        }

        while let character = iterator.next() {
            guard character == "%" else {
                output.append(character)
                continue
            }
            guard let code = iterator.next() else {
                output.append("%")
                break
            }
            switch code {
            case "Y": output += String(format: "%04d", parts.year ?? 0)
            case "y": output += String(format: "%02d", (parts.year ?? 0) % 100)
            case "m": output += String(format: "%02d", parts.month ?? 0)
            case "b": output += names("MMM")
            case "B": output += names("MMMM")
            case "d": output += String(format: "%02d", parts.day ?? 0)
            case "j": output += String(format: "%03d", calendar.ordinality(of: .day, in: .year, for: date) ?? 0)
            case "A": output += names("EEEE")
            case "a": output += names("EEE")
            case "W":
                var iso = Calendar(identifier: .iso8601)
                iso.timeZone = calendar.timeZone
                output += String(format: "%02d", iso.component(.weekOfYear, from: date))
            case "Q": output += String(((parts.month ?? 1) - 1) / 3 + 1)
            case "H": output += String(format: "%02d", parts.hour ?? 0)
            case "I":
                let hour = (parts.hour ?? 0) % 12
                output += String(format: "%02d", hour == 0 ? 12 : hour)
            case "p": output += (parts.hour ?? 0) < 12 ? "AM" : "PM"
            case "M": output += String(format: "%02d", parts.minute ?? 0)
            case "S": output += String(format: "%02d", parts.second ?? 0)
            case "t": output += Timecode.encode(date)
            case "n": output += (appName?.isEmpty == false ? appName! : "Screen")
            case "%": output += "%"
            default:
                // Unknown tokens are kept literally so typos are visible in the preview.
                output.append("%")
                output.append(code)
            }
        }
        return Self.sanitize(output)
    }

    /// Makes a string safe to use as a single path component on macOS.
    public static func sanitize(_ name: String) -> String {
        var cleaned = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // A leading dot would hide the file in Finder.
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        if cleaned.isEmpty { cleaned = "Snippy" }
        // HFS+/APFS limit is 255 UTF-8 bytes; keep room for an extension and a " 99" suffix.
        while cleaned.utf8.count > 230 { cleaned.removeLast() }
        return cleaned
    }
}

/// Snippy's `%t` timecode: seconds since 2024-01-01 00:00:00 UTC written in base 26 using the
/// letters a–z, zero-padded to 7 letters. Fixed width means plain alphabetical sorting is
/// chronological; 26⁷ seconds covers ~254 years.
public enum Timecode {
    public static let epoch = Date(timeIntervalSince1970: 1_704_067_200) // 2024-01-01T00:00:00Z
    public static let width = 7

    public static func encode(_ date: Date) -> String {
        var value = max(0, Int(date.timeIntervalSince(epoch).rounded(.down)))
        var letters: [Character] = []
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz")
        repeat {
            letters.append(alphabet[value % 26])
            value /= 26
        } while value > 0
        while letters.count < width { letters.append("a") }
        return String(letters.reversed())
    }

    public static func decode(_ code: String) -> Date? {
        var value = 0
        for scalar in code.unicodeScalars {
            guard scalar.value >= 97, scalar.value <= 122 else { return nil }
            value = value * 26 + Int(scalar.value - 97)
        }
        return epoch.addingTimeInterval(TimeInterval(value))
    }
}
