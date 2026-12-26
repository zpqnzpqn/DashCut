import AVFoundation
import Foundation

/// Parses dashcam recording timestamps from filenames, AVAsset metadata, or filesystem attributes.
public enum TimestampParser: Sendable {
    private struct PatternRule: Sendable {
        let pattern: String
        let twoDigitYear: Bool
    }

    /// Ordered from most specific (4-digit year formats) to 2-digit year formats.
    private static let rules: [PatternRule] = [
        // 1. YYYY-MM-DD[_ -T]HH[-:_]MM[-:_]SS (e.g. 2026-12-26_14-30-00.mov, 2026-12-26T14-30-00.mp4)
        PatternRule(
            pattern: #"(?:^|[^0-9])(\d{4})[-_.](\d{2})[-_.](\d{2})[_\sT-](\d{2})[-_:.](\d{2})[-_:.](\d{2})(?:[^0-9]|$)"#,
            twoDigitYear: false
        ),
        // 2. YYYY_MMDD_HHMMSS (e.g. Viofo 2026_1226_143000_001.MP4)
        PatternRule(
            pattern: #"(?:^|[^0-9])(\d{4})[-_](\d{2})(\d{2})[-_](\d{2})(\d{2})(\d{2})(?:[^0-9]|$)"#,
            twoDigitYear: false
        ),
        // 3. YYYYMMDD[_-]HHMMSS (e.g. 20261226_143000.mp4, NO20261226-143000-000123.MP4, REC_20261226_143000_F.mp4)
        PatternRule(
            pattern: #"(?:^|[^0-9])(\d{4})(\d{2})(\d{2})[-_\s](\d{2})(\d{2})(\d{2})(?:[^0-9]|$)"#,
            twoDigitYear: false
        ),
        // 4. Compact 14-digit YYYYMMDDHHMMSS (e.g. 20261226143000_0001.mp4, 20261226143000.mp4)
        PatternRule(
            pattern: #"(?:^|[^0-9])(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(?:[^0-9]|$)"#,
            twoDigitYear: false
        ),
        // 5. YYMMDD[-_]HHMMSS with optional prefix/suffix (e.g. FILE261226-143012F.TS, MOVI261226_143012R.MP4)
        PatternRule(
            pattern: #"(?:^|[^0-9])(\d{2})(\d{2})(\d{2})[-_](\d{2})(\d{2})(\d{2})(?:[^0-9]|$)"#,
            twoDigitYear: true
        ),
        // 6. Compact 12-digit YYMMDDHHMMSS with optional prefix/suffix (e.g. REC261226143012F.mp4)
        PatternRule(
            pattern: #"(?:^|[^0-9])(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(?:[^0-9]|$)"#,
            twoDigitYear: true
        ),
    ]

    /// Attempts to parse a recording start `Date` from a dashcam filename.
    public static func parseFromFilename(_ filename: String, timeZone: TimeZone = .current) -> Date? {
        let stem = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        let nsStem = stem as NSString
        let fullRange = NSRange(location: 0, length: nsStem.length)

        for rule in rules {
            guard let regex = try? NSRegularExpression(pattern: rule.pattern) else { continue }
            guard let match = regex.firstMatch(in: stem, range: fullRange),
                  match.numberOfRanges >= 7 else {
                continue
            }

            func intGroup(_ index: Int) -> Int? {
                let range = match.range(at: index)
                guard range.location != NSNotFound else { return nil }
                return Int(nsStem.substring(with: range))
            }

            guard var year = intGroup(1),
                  let month = intGroup(2),
                  let day = intGroup(3),
                  let hour = intGroup(4),
                  let minute = intGroup(5),
                  let second = intGroup(6) else {
                continue
            }

            if rule.twoDigitYear {
                year += 2000
            }

            if let date = makeValidatedDate(
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute,
                second: second,
                timeZone: timeZone
            ) {
                return date
            }
        }

        return nil
    }

    /// Detects the start date of a video clip by checking:
    /// 1. Filename timestamp patterns
    /// 2. `AVAsset` `creationDate` metadata
    /// 3. File modification date / creation date
    public static func detectStartDate(for url: URL, timeZone: TimeZone = .current) async -> Date? {
        if let parsed = parseFromFilename(url.lastPathComponent, timeZone: timeZone) {
            return parsed
        }

        let asset = AVURLAsset(url: url)
        if let creationItem = try? await asset.load(.creationDate) {
            if let date = try? await creationItem.load(.dateValue) {
                return date
            }
            if let stringValue = try? await creationItem.load(.stringValue) {
                let isoFormatter = ISO8601DateFormatter()
                isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let date = isoFormatter.date(from: stringValue) {
                    return date
                }
                isoFormatter.formatOptions = [.withInternetDateTime]
                if let date = isoFormatter.date(from: stringValue) {
                    return date
                }
            }
        }

        if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey]) {
            if let modDate = values.contentModificationDate {
                return modDate
            }
            if let createDate = values.creationDate {
                return createDate
            }
        }

        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) {
            if let modDate = attrs[.modificationDate] as? Date {
                return modDate
            }
            if let createDate = attrs[.creationDate] as? Date {
                return createDate
            }
        }

        return nil
    }

    /// Shifts a base recording date forward by the given trim start offset in seconds.
    public static func adjustedDate(baseDate: Date, trimStartSeconds: Double) -> Date {
        baseDate.addingTimeInterval(trimStartSeconds)
    }

    private static func makeValidatedDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        second: Int,
        timeZone: TimeZone
    ) -> Date? {
        guard (2000...2099).contains(year),
              (1...12).contains(month),
              (1...31).contains(day),
              (0...23).contains(hour),
              (0...59).contains(minute),
              (0...59).contains(second) else {
            return nil
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second

        guard let date = calendar.date(from: components) else {
            return nil
        }

        // Reject rolled-over dates such as Feb 30 -> Mar 2.
        let verified = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard verified.year == year,
              verified.month == month,
              verified.day == day,
              verified.hour == hour,
              verified.minute == minute,
              verified.second == second else {
            return nil
        }

        return date
    }
}
