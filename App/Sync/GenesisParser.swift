import Foundation

/// Reads the Genesis Parent Portal gradebook "Assignments" table.
/// Genesis layouts vary by district, so this works from cell text, not fixed columns:
/// a row is an assignment when it has a date cell; the course follows the date,
/// the assignment name follows the course, and "Missing" anywhere in the row flags it.
struct GenesisAssignment: Equatable {
    var title: String
    var course: String
    var due: Date?
    var isMissing: Bool
    var points: String?
    var period: String? = nil
}

enum GenesisParser {
    static func parse(rows: [[String]], now: Date = Date()) -> [GenesisAssignment] {
        var out: [GenesisAssignment] = []
        for raw in rows {
            let cells = raw.map(clean).filter { !$0.isEmpty }
            guard cells.count >= 3 else { continue }
            guard let dateIdx = cells.firstIndex(where: { date(in: $0, now: now) != nil }) else { continue }
            let rest = Array(cells[(dateIdx + 1)...])
            guard rest.count >= 2 else { continue }
            let course = firstLine(rest[0])
            let title = firstLine(rest[1])
            guard !title.isEmpty, title.count < 200, !looksLikeHeader(title) else { continue }
            let rowText = cells.joined(separator: " ").lowercased()
            let missing = rowText.contains("missing") || rowText.contains("not turned in")
            let points = rest.dropFirst(2).first(where: { $0.range(of: #"\d+(\.\d+)?\s*/\s*\d+"#, options: .regularExpression) != nil })
            let period = cells.first { $0.range(of: #"^(mp|q|marking period|quarter)\s*\d"#, options: [.regularExpression, .caseInsensitive]) != nil }
            out.append(GenesisAssignment(title: title, course: course, due: date(in: cells[dateIdx], now: now), isMissing: missing, points: points, period: period))
        }
        return out
    }

    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{00A0}", with: " ")
            .components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static func firstLine(_ s: String) -> String { s.components(separatedBy: "\n").first ?? s }

    static func looksLikeHeader(_ s: String) -> Bool {
        ["assignment", "course", "due", "grade", "mp"].contains(s.lowercased())
    }

    /// Finds "11/25", "11/25/26" or "11/25/2026" in a cell. Year-less dates pick the year closest to now.
    static func date(in cell: String, now: Date) -> Date? {
        guard let r = cell.range(of: #"\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#, options: .regularExpression) else { return nil }
        let parts = cell[r].split(separator: "/").compactMap { Int($0) }
        guard parts.count >= 2, (1...12).contains(parts[0]), (1...31).contains(parts[1]) else { return nil }
        let cal = Calendar.current
        func make(_ y: Int) -> Date? {
            cal.date(from: DateComponents(year: y, month: parts[0], day: parts[1], hour: 23, minute: 59))
        }
        if parts.count == 3 {
            let y = parts[2] < 100 ? 2000 + parts[2] : parts[2]
            return make(y)
        }
        let y = cal.component(.year, from: now)
        let candidates = [y - 1, y, y + 1].compactMap(make)
        return candidates.min(by: { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) })
    }
}
