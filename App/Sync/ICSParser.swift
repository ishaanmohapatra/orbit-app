import Foundation

/// Minimal, tolerant iCalendar (RFC 5545) reader for the Schoology calendar feed.
struct ICSEvent: Equatable {
    var uid: String
    var summary: String
    var start: Date?
    var allDay: Bool
    var url: URL?
    var description: String
    var location: String
    var categories: String
}

enum ICSParser {
    static func parse(_ text: String, defaultTimeZone: TimeZone = .current) -> [ICSEvent] {
        // 1. unfold continuation lines
        var lines: [String] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n") {
            if (raw.hasPrefix(" ") || raw.hasPrefix("\t")), !lines.isEmpty {
                lines[lines.count - 1] += String(raw.dropFirst())
            } else {
                lines.append(raw)
            }
        }

        var events: [ICSEvent] = []
        var cur: [String: (params: [String: String], value: String)]? = nil

        for line in lines {
            if line == "BEGIN:VEVENT" { cur = [:]; continue }
            if line == "END:VEVENT" {
                if let c = cur { events.append(makeEvent(c, tz: defaultTimeZone)) }
                cur = nil; continue
            }
            guard cur != nil, let colon = firstUnquotedColon(line) else { continue }
            let head = String(line[..<colon])
            let value = String(line[line.index(after: colon)...])
            var parts = head.components(separatedBy: ";")
            let name = parts.removeFirst().uppercased()
            var params: [String: String] = [:]
            for p in parts {
                let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 { params[kv[0].uppercased()] = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            }
            if cur?[name] == nil { cur?[name] = (params, value) }
        }
        return events
    }

    private static func firstUnquotedColon(_ s: String) -> String.Index? {
        var inQuote = false
        for i in s.indices {
            let ch = s[i]
            if ch == "\"" { inQuote.toggle() }
            else if ch == ":" && !inQuote { return i }
        }
        return nil
    }

    private static func makeEvent(_ c: [String: (params: [String: String], value: String)], tz: TimeZone) -> ICSEvent {
        let summary = unescape(c["SUMMARY"]?.value ?? "Untitled")
        var start: Date? = nil
        var allDay = false
        if let ds = c["DTSTART"] {
            (start, allDay) = parseDate(ds.value, params: ds.params, tz: tz)
        }
        if start == nil, let due = c["DUE"] { (start, allDay) = parseDate(due.value, params: due.params, tz: tz) }
        let urlString = c["URL"]?.value.trimmingCharacters(in: .whitespaces)
        let url = urlString.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        let desc = unescape(c["DESCRIPTION"]?.value ?? "")
        return ICSEvent(uid: c["UID"]?.value ?? summary + (start.map { "\($0.timeIntervalSince1970)" } ?? ""),
                        summary: summary, start: start, allDay: allDay,
                        url: url ?? firstHTTPS(in: desc),
                        description: desc,
                        location: unescape(c["LOCATION"]?.value ?? ""),
                        categories: unescape(c["CATEGORIES"]?.value ?? ""))
    }

    static func parseDate(_ v: String, params: [String: String], tz: TimeZone) -> (Date?, Bool) {
        let value = v.trimmingCharacters(in: .whitespaces)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        if params["VALUE"] == "DATE" || value.count == 8 {
            f.dateFormat = "yyyyMMdd"
            f.timeZone = tz
            guard let d = f.date(from: value) else { return (nil, true) }
            // All-day items are treated as due at 11:59 pm that day.
            var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
            return (cal.date(bySettingHour: 23, minute: 59, second: 0, of: d), true)
        }
        if value.hasSuffix("Z") {
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            return (f.date(from: value), false)
        }
        f.timeZone = params["TZID"].flatMap(TimeZone.init(identifier:)) ?? tz
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        return (f.date(from: value), false)
    }

    static func unescape(_ s: String) -> String {
        var out = ""
        var it = s.makeIterator()
        while let ch = it.next() {
            if ch == "\\", let n = it.next() {
                switch n {
                case "n", "N": out.append("\n")
                case ",", ";", "\\": out.append(n)
                default: out.append(n)
                }
            } else { out.append(ch) }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func firstHTTPS(in text: String) -> URL? {
        guard let r = text.range(of: #"https://[^\s<>"]+"#, options: .regularExpression) else { return nil }
        return URL(string: String(text[r]))
    }
}
