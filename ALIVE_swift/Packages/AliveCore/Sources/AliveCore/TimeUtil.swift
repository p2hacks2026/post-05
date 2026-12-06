import Foundation

private func pad2(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }

public enum DayKey {
    /// ローカル日付キー YYYY-MM-DD
    public static func of(_ ts: Ms, calendar: Calendar = .current) -> String {
        let d = Date(timeIntervalSince1970: ts / 1000)
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return "\(c.year ?? 0)-\(pad2(c.month ?? 0))-\(pad2(c.day ?? 0))"
    }

    /// ts を含む日から過去 n 日分の日付キー（古い順）
    public static func lastNDays(_ ts: Ms, _ n: Int, calendar: Calendar = .current) -> [String] {
        let d = Date(timeIntervalSince1970: ts / 1000)
        // 夏時間をまたいでも日付がずれないよう正午基準
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: d) ?? d
        return (0..<n).reversed().compactMap { i in
            calendar.date(byAdding: .day, value: -i, to: noon).map { of($0.timeIntervalSince1970 * 1000, calendar: calendar) }
        }
    }

    /// ts の翌日 0:00（ローカル）
    public static func nextMidnight(after ts: Ms, calendar: Calendar = .current) -> Ms {
        let d = Date(timeIntervalSince1970: ts / 1000)
        let start = calendar.startOfDay(for: d)
        let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return next.timeIntervalSince1970 * 1000
    }

    public static func weekdayLabel(_ key: String, calendar: Calendar = .current) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return "" }
        let w = calendar.component(.weekday, from: date) // 1 = 日曜
        return ["日", "月", "火", "水", "木", "金", "土"][(w - 1) % 7]
    }
}

public enum TimeFormat {
    /// 残り時間表示 mm:ss / h:mm:ss
    public static func clock(_ ms: Ms) -> String {
        let total = Swift.max(0, Int((ms / 1000).rounded(.up)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? "\(h):\(pad2(m)):\(pad2(s))" : "\(pad2(m)):\(pad2(s))"
    }

    /// 「25分」「1時間30分」
    public static func duration(_ ms: Ms) -> String {
        let min = Int((ms / 60_000).rounded())
        if min < 60 { return "\(min)分" }
        let h = min / 60
        let m = min % 60
        return m == 0 ? "\(h)時間" : "\(h)時間\(m)分"
    }
}

public enum IDs {
    /// 端末内で十分に一意なID
    public static func make(_ prefix: String) -> String {
        "\(prefix)_\(UUID().uuidString.lowercased())"
    }
}

public func clamp(_ v: Double, _ lo: Double = 0, _ hi: Double = 100) -> Double {
    Swift.min(hi, Swift.max(lo, v))
}
