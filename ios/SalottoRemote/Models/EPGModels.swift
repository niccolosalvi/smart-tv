import Foundation

enum ChannelCategory: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case all
    case generalisti
    case cinema
    case intrattenimento
    case info
    case ragazzi

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "Tutti"
        case .generalisti: "Generalisti"
        case .cinema: "Cinema e serie"
        case .intrattenimento: "Intrattenimento"
        case .info: "News e sport"
        case .ragazzi: "Ragazzi"
        }
    }

    var badgeTitle: String {
        switch self {
        case .all: "Tutti"
        case .generalisti: "Generalisti"
        case .cinema: "Cinema"
        case .intrattenimento: "Intrattenimento"
        case .info: "News e sport"
        case .ragazzi: "Ragazzi"
        }
    }
}

struct ChannelInfo: Identifiable, Hashable, Sendable {
    let number: String
    let name: String
    let category: ChannelCategory

    var id: String { number }
    var numericOrder: Int { Int(number) ?? 9999 }
}

/// Catalogo locale dei 45 canali del digitale terrestre e dei 6 preferiti predefiniti (`epg.py`).
enum ChannelCatalog {
    static let defaultFavorites: [String] = ["5", "6", "8", "9", "20", "52"]

    static let allChannels: [ChannelInfo] = [
        ChannelInfo(number: "1", name: "Rai 1", category: .generalisti),
        ChannelInfo(number: "2", name: "Rai 2", category: .generalisti),
        ChannelInfo(number: "3", name: "Rai 3", category: .generalisti),
        ChannelInfo(number: "4", name: "Rete 4", category: .generalisti),
        ChannelInfo(number: "5", name: "Canale 5", category: .generalisti),
        ChannelInfo(number: "6", name: "Italia 1", category: .generalisti),
        ChannelInfo(number: "7", name: "La7", category: .generalisti),
        ChannelInfo(number: "8", name: "TV8", category: .generalisti),
        ChannelInfo(number: "9", name: "NOVE", category: .generalisti),
        ChannelInfo(number: "20", name: "20 Mediaset", category: .cinema),
        ChannelInfo(number: "21", name: "Rai 4", category: .cinema),
        ChannelInfo(number: "22", name: "Iris", category: .cinema),
        ChannelInfo(number: "23", name: "Rai 5", category: .intrattenimento),
        ChannelInfo(number: "24", name: "Rai Movie", category: .cinema),
        ChannelInfo(number: "25", name: "Rai Premium", category: .cinema),
        ChannelInfo(number: "26", name: "Cielo", category: .intrattenimento),
        ChannelInfo(number: "27", name: "Twentyseven", category: .cinema),
        ChannelInfo(number: "28", name: "TV2000", category: .generalisti),
        ChannelInfo(number: "29", name: "La7d", category: .intrattenimento),
        ChannelInfo(number: "30", name: "La5", category: .intrattenimento),
        ChannelInfo(number: "31", name: "Real Time", category: .intrattenimento),
        ChannelInfo(number: "33", name: "Food Network", category: .intrattenimento),
        ChannelInfo(number: "34", name: "Cine34", category: .cinema),
        ChannelInfo(number: "35", name: "Focus", category: .intrattenimento),
        ChannelInfo(number: "36", name: "RTL 102.5", category: .intrattenimento),
        ChannelInfo(number: "37", name: "Warner TV", category: .cinema),
        ChannelInfo(number: "38", name: "Giallo", category: .cinema),
        ChannelInfo(number: "39", name: "Top Crime", category: .cinema),
        ChannelInfo(number: "40", name: "Boing", category: .ragazzi),
        ChannelInfo(number: "41", name: "K2", category: .ragazzi),
        ChannelInfo(number: "42", name: "Rai Gulp", category: .ragazzi),
        ChannelInfo(number: "43", name: "Rai Yoyo", category: .ragazzi),
        ChannelInfo(number: "44", name: "Frisbee", category: .ragazzi),
        ChannelInfo(number: "46", name: "Cartoonito", category: .ragazzi),
        ChannelInfo(number: "47", name: "Super!", category: .ragazzi),
        ChannelInfo(number: "48", name: "Rai News 24", category: .info),
        ChannelInfo(number: "49", name: "Mediaset Italia 2", category: .cinema),
        ChannelInfo(number: "50", name: "Sky TG24", category: .info),
        ChannelInfo(number: "51", name: "TGCOM24", category: .info),
        ChannelInfo(number: "52", name: "DMAX", category: .intrattenimento),
        ChannelInfo(number: "54", name: "Rai Storia", category: .intrattenimento),
        ChannelInfo(number: "56", name: "HGTV", category: .intrattenimento),
        ChannelInfo(number: "58", name: "Rai Sport", category: .info),
        ChannelInfo(number: "60", name: "Sportitalia", category: .info),
        ChannelInfo(number: "67", name: "R101 TV", category: .intrattenimento)
    ]

    static let byNumber: [String: ChannelInfo] = Dictionary(
        uniqueKeysWithValues: allChannels.map { ($0.number, $0) }
    )

    static func name(for number: String) -> String {
        byNumber[number]?.name ?? "Canale \(number)"
    }
}

struct EPGProgram: Codable, Identifiable, Hashable, Sendable {
    let start: Double
    let end: Double
    let title: String
    let desc: String?

    var id: String { "\(Int(start))-\(Int(end))-\(title)" }

    func isLive(at timestamp: TimeInterval) -> Bool {
        start <= timestamp && timestamp < end
    }

    func isPast(at timestamp: TimeInterval) -> Bool {
        end <= timestamp
    }

    func progress(at timestamp: TimeInterval) -> Double {
        guard end > start, isLive(at: timestamp) else { return 0 }
        return min(1, max(0, (timestamp - start) / (end - start)))
    }

    var formattedDuration: String {
        let mins = max(1, Int(round((end - start) / 60)))
        if mins < 60 { return "\(mins) min" }
        let h = mins / 60
        let m = mins % 60
        return m > 0 ? "\(h)h \(m)m" : "\(h)h"
    }
}

struct EPGFavoriteChannel: Codable, Identifiable, Equatable, Sendable {
    let number: String
    let name: String
    let current: EPGProgram?
    let next: EPGProgram?

    var id: String { number }
}

struct EPGSnapshot: Codable, Equatable, Sendable {
    let source: String
    let sourceURL: String?
    let updatedAt: Double?
    let downloadedAt: Double?
    let sourceUpdatedAt: Double?
    let serverTime: Double
    let autoRefresh: Bool
    let nextRefreshAt: Double?
    let stale: Bool
    let error: String?
    let channels: [EPGFavoriteChannel]

    enum CodingKeys: String, CodingKey {
        case source
        case sourceURL = "source_url"
        case updatedAt = "updated_at"
        case downloadedAt = "downloaded_at"
        case sourceUpdatedAt = "source_updated_at"
        case serverTime = "server_time"
        case autoRefresh = "auto_refresh"
        case nextRefreshAt = "next_refresh_at"
        case stale, error, channels
    }
}

struct EPGFullChannel: Codable, Identifiable, Equatable, Sendable {
    let number: String
    let name: String
    let category: String
    let current: EPGProgram?
    let next: EPGProgram?
    let programs: [EPGProgram]

    var id: String { number }

    var channelCategory: ChannelCategory {
        ChannelCategory(rawValue: category) ?? .generalisti
    }

    func liveProgram(at now: TimeInterval) -> EPGProgram? {
        programs.first(where: { $0.isLive(at: now) }) ?? current
    }

    func nextProgram(at now: TimeInterval) -> EPGProgram? {
        programs.first(where: { $0.start > now }) ?? next
    }
}

struct EPGFullSnapshot: Codable, Equatable, Sendable {
    let source: String
    let sourceURL: String?
    let updatedAt: Double?
    let downloadedAt: Double?
    let sourceUpdatedAt: Double?
    let serverTime: Double
    let autoRefresh: Bool
    let nextRefreshAt: Double?
    let stale: Bool
    let error: String?
    let days: [String]
    let selectedDay: String?
    let channels: [EPGFullChannel]

    enum CodingKeys: String, CodingKey {
        case source
        case sourceURL = "source_url"
        case updatedAt = "updated_at"
        case downloadedAt = "downloaded_at"
        case sourceUpdatedAt = "source_updated_at"
        case serverTime = "server_time"
        case autoRefresh = "auto_refresh"
        case nextRefreshAt = "next_refresh_at"
        case stale, error, days
        case selectedDay = "selected_day"
        case channels
    }
}

/// Formattazione coerente nel fuso orario italiano (`Europe/Rome`), come in `epg.py` e `palinsesto.html`.
enum ItalyDateFormatting {
    static let romeTimeZone = TimeZone(identifier: "Europe/Rome") ?? .current
    static let italianLocale = Locale(identifier: "it_IT")

    private static var romeCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = romeTimeZone
        cal.locale = italianLocale
        return cal
    }

    static func timeString(from timestamp: TimeInterval) -> String {
        let formatter = DateFormatter()
        formatter.locale = italianLocale
        formatter.timeZone = romeTimeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: timestamp))
    }

    static func dateTimeString(from timestamp: TimeInterval) -> String {
        let formatter = DateFormatter()
        formatter.locale = italianLocale
        formatter.timeZone = romeTimeZone
        formatter.dateFormat = "dd/MM/yyyy, HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: timestamp))
    }

    static func dayKey(from timestamp: TimeInterval) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = romeTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: timestamp))
    }

    static func dayLabel(for dayKey: String, relativeTo todayKey: String) -> String {
        guard let target = parseDayKey(dayKey), let today = parseDayKey(todayKey) else {
            return dayKey
        }
        let cal = romeCalendar
        let diff = cal.dateComponents([.day], from: today, to: target).day ?? 0
        switch diff {
        case 0: return "Oggi"
        case 1: return "Domani"
        case -1: return "Ieri"
        default:
            let formatter = DateFormatter()
            formatter.locale = italianLocale
            formatter.timeZone = romeTimeZone
            formatter.dateFormat = "EEE dd/MM"
            return formatter.string(from: target).capitalized
        }
    }

    static func dayBounds(for dayKey: String) -> (start: TimeInterval, end: TimeInterval)? {
        guard let start = parseDayKey(dayKey),
              let end = romeCalendar.date(byAdding: .day, value: 1, to: start)
        else {
            return nil
        }
        return (start.timeIntervalSince1970, end.timeIntervalSince1970)
    }

    /// Fascia Prima Serata italiana: 20:30 – 23:00 ora locale di Roma.
    static func primeTimeBounds(for dayKey: String) -> (start: TimeInterval, end: TimeInterval)? {
        guard let midnight = parseDayKey(dayKey) else { return nil }
        let cal = romeCalendar
        guard let start = cal.date(bySettingHour: 20, minute: 30, second: 0, of: midnight),
              let end = cal.date(bySettingHour: 23, minute: 0, second: 0, of: midnight)
        else {
            return nil
        }
        return (start.timeIntervalSince1970, end.timeIntervalSince1970)
    }

    private static func parseDayKey(_ dayKey: String) -> Date? {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var comps = DateComponents()
        comps.calendar = romeCalendar
        comps.timeZone = romeTimeZone
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        return comps.date
    }

    static func formatEPGStatusFooter(
        source: String,
        updatedAt: Double?,
        downloadedAt: Double?,
        sourceUpdatedAt: Double?,
        stale: Bool,
        error: String?,
        autoRefresh: Bool,
        nextRefreshAt: Double?
    ) -> String {
        guard let downloaded = downloadedAt ?? updatedAt else {
            return "Guida non disponibile · nuovo tentativo automatico sul server."
        }
        var parts: [String] = [
            source,
            "scaricata \(dateTimeString(from: downloaded))"
        ]
        if let sourceUpdatedAt {
            parts.append("file fonte \(dateTimeString(from: sourceUpdatedAt))")
        }
        if stale {
            parts.append("dati da aggiornare")
        } else if error != nil {
            parts.append("ultimo download fallito, uso cache")
        }
        parts.append("orari Italia · palinsesto previsto")
        parts.append(autoRefresh ? "aggiornamento automatico attivo" : "aggiornamento automatico non attivo")
        if let nextRefreshAt {
            parts.append("prossimo tentativo \(dateTimeString(from: nextRefreshAt))")
        }
        return parts.joined(separator: " · ")
    }
}
