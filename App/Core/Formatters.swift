import Foundation

enum DateFmt {
    static let locale = Locale(identifier: "tr_TR")

    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func parse(_ s: String?) -> Date? {
        guard let s = s else { return nil }
        if s.count == 10 { return dayParser.date(from: s) }
        return isoFrac.date(from: s) ?? iso.date(from: s)
    }

    static func dayString(_ d: Date) -> String { dayParser.string(from: d) }
    static func isoString(_ d: Date) -> String { isoFrac.string(from: d) }

    static func format(_ s: String?, _ template: String) -> String {
        guard let d = parse(s) else { return s ?? "" }
        return format(d, template)
    }

    static func format(_ d: Date, _ template: String) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: d)
    }

    /// 14 Aralık 2026
    static func long(_ s: String?) -> String { format(s, "d MMMM y") }
    /// 14 Ara
    static func short(_ s: String?) -> String { format(s, "d MMM") }
    /// 14 Aralık Pazartesi
    static func dayWithWeekday(_ s: String?) -> String { format(s, "d MMMM EEEE") }
    /// Aralık 2026
    static func month(_ s: String?) -> String { format(s?.count == 7 ? s! + "-01" : s, "MMMM y") }

    static func relative(_ s: String?) -> String {
        guard let d = parse(s) else { return "" }
        let f = RelativeDateTimeFormatter()
        f.locale = locale
        f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
    }

    static func daysUntil(_ day: String) -> Int {
        guard let d = parse(day) else { return 0 }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: d)).day ?? 0
    }

    static func untilText(_ day: String) -> String {
        let n = daysUntil(day)
        switch n {
        case 0: return "Bugün"
        case 1: return "Yarın"
        case let x where x < 0: return "\(-x) gün önce"
        default: return "\(n) gün sonra"
        }
    }

    static let weekdays = ["Pazartesi", "Salı", "Çarşamba", "Perşembe", "Cuma", "Cumartesi", "Pazar"]

    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

enum NumFmt {
    static func amount(_ v: Double, currency: String = "TRY") -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = DateFmt.locale
        f.currencyCode = currency
        f.maximumFractionDigits = v == v.rounded() ? 0 : 2
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    static func short(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }
}

extension String {
    var initials: String {
        let parts = split(separator: " ").prefix(2)
        return parts.map { String($0.prefix(1)) }.joined().uppercased()
    }
}
