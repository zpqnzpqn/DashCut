import Foundation

/// Deterministic naming, deadline evaluation, and text summary formatting for exported cases.
public enum CaseNaming: Sendable {
    private static let illegalFilenameCharacters: CharacterSet = CharacterSet(
        charactersIn: "/\\:*?\"<>|"
    )
    .union(.whitespacesAndNewlines)
    .union(.controlCharacters)

    /// Uppercases the license plate and strips whitespace and illegal filename characters (`/ \ : * ? " < > |`).
    public static func sanitizeLicensePlate(_ plate: String) -> String {
        let scalars = plate.uppercased().unicodeScalars.filter { scalar in
            !illegalFilenameCharacters.contains(scalar)
        }
        return String(String.UnicodeScalarView(scalars))
    }

    /// Generates `YYYYMMDD_HHmm_<PLATE>` (falling back to `NOPLATE` when the sanitized plate is empty).
    public static func folderName(
        for caseData: ViolationCase,
        timeZone: TimeZone = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd_HHmm"

        let dateStamp = formatter.string(from: caseData.violationDate)
        let sanitizedPlate = sanitizeLicensePlate(caseData.licensePlate)
        let plateComponent = sanitizedPlate.isEmpty ? "NOPLATE" : sanitizedPlate
        return "\(dateStamp)_\(plateComponent)"
    }

    /// Returns a unique directory URL under `root`, appending `_2`, `_3`, ... if a folder already exists.
    public static func uniqueFolderURL(
        root: URL,
        baseName: String,
        fileManager: FileManager = .default
    ) -> URL {
        let initial = root.appendingPathComponent(baseName, isDirectory: true)
        if !fileManager.fileExists(atPath: initial.path) {
            return initial
        }

        var suffix = 2
        while true {
            let candidate = root.appendingPathComponent("\(baseName)_\(suffix)", isDirectory: true)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            suffix += 1
        }
    }

    /// Evaluates the statutory 7-day traffic violation reporting deadline under Taiwan Road Traffic
    /// Management and Penalty Act Art. 7-1.
    ///
    /// Violation date is Day 1; the latest permissible filing date is Day 7 (6 calendar days after
    /// the violation date):
    /// - Day 1..5 -> `.safe(daysLeft: 6...2)`
    /// - Day 6 -> `.urgent(daysLeft: 1)`
    /// - Day 7 -> `.urgent(daysLeft: 0)`
    /// - Day 8+ -> `.expired(daysOver: 1...)`
    public static func deadlineStatus(
        violationDate: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> DeadlineStatus {
        let startViolation = calendar.startOfDay(for: violationDate)
        let startNow = calendar.startOfDay(for: now)
        let elapsedDays = calendar.dateComponents([.day], from: startViolation, to: startNow).day ?? 0
        let remaining = 6 - elapsedDays

        if remaining < 0 {
            return .expired(daysOver: -remaining)
        } else if remaining <= 1 {
            return .urgent(daysLeft: remaining)
        } else {
            return .safe(daysLeft: remaining)
        }
    }

    /// Formats a human-readable case summary for `info.txt` and one-click clipboard copy.
    public static func formatCaseSummary(
        caseData: ViolationCase,
        portal: (any ReportPortalAdapter)?,
        timeZone: TimeZone = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        let sanitizedPlate = sanitizeLicensePlate(caseData.licensePlate)
        let plateDisplay = sanitizedPlate.isEmpty ? "未填寫" : sanitizedPlate
        let dateDisplay = formatter.string(from: caseData.violationDate)

        var lines: [String] = []
        lines.append("=== DashCut 交通違規檢舉案件摘要 ===")

        if let portal {
            lines.append("檢舉平台：\(portal.displayName) (\(portal.portalID))")
            lines.append("平台網址：\(portal.entryURL.absoluteString)")
        } else {
            lines.append("檢舉平台：\(caseData.portalID)")
        }

        lines.append("車牌號碼：\(plateDisplay)")
        lines.append("車種：\(caseData.vehicleType.displayName)")
        lines.append("違規時間：\(dateDisplay)")

        let locationParts = [caseData.district, caseData.precinctArea]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !locationParts.isEmpty {
            lines.append("行政區／分局：\(locationParts.joined(separator: " / "))")
        }

        let address = caseData.address.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("違規地點：\(address.isEmpty ? "未填寫" : address)")

        let categoryCode = caseData.violationCategoryCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let categoryTitle = portal?.violationCategories.first(where: { $0.code == categoryCode })?.title
        let subItem = caseData.violationSubItem.trimmingCharacters(in: .whitespacesAndNewlines)
        if !categoryCode.isEmpty || !subItem.isEmpty {
            var violationParts: [String] = []
            if !categoryCode.isEmpty {
                if let categoryTitle, !categoryTitle.isEmpty {
                    violationParts.append("\(categoryCode) \(categoryTitle)")
                } else {
                    violationParts.append(categoryCode)
                }
            }
            if !subItem.isEmpty {
                violationParts.append(subItem)
            }
            lines.append("違規項目：\(violationParts.joined(separator: " - "))")
        }

        if let coordinate = caseData.resolvedCoordinate {
            lines.append(
                String(
                    format: "座標：%.6f, %.6f",
                    coordinate.latitude,
                    coordinate.longitude
                )
            )
        }

        if caseData.isNearSanminBoundary {
            lines.append("提醒：地點鄰近三民一／三民二分局限界，請確認轄區分局。")
        }

        let notes = caseData.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            lines.append("備註：\(notes)")
        }

        return lines.joined(separator: "\n") + "\n"
    }
}
