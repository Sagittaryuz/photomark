import Foundation

/// Gallery preferences are shared by every tab. A destination is an account
/// hash only; authentication and organization checks remain in the gallery.
struct GallerySharedFilters: Codable, Equatable {
    static let defaultsKey = "native.gallery.sharedFilters.v1"
    var date: GalleryDateFilter?
    var followsToday: Bool
    var origin: String?
    var destination: CloudDeliveryPlan.Destination?
    var upload: String
    var profile: UUID?
    var profileScope: String?
    var historicalScope: String?

    func resolvedDate(now: Date = Date(), calendar: Calendar = .current) -> GalleryDateFilter? {
        followsToday ? .today(now: now, calendar: calendar) : date
    }

    private var isValid: Bool {
        guard [nil, "local", "google", "oneDrive"].contains(origin),
              ["Todos os envios", "Envio pendente", "Disponível na nuvem"].contains(upload),
              [nil, "local", "organization"].contains(profileScope),
              [nil, "local"].contains(historicalScope),
              !(followsToday && date == nil),
              !(profileScope != nil && historicalScope != nil),
              !(profile == nil && (profileScope != nil || historicalScope != nil)),
              !(profile != nil && profileScope == nil && historicalScope == nil) else { return false }
        if let date {
            guard date.start.timeIntervalSinceReferenceDate.isFinite,
                  date.end.timeIntervalSinceReferenceDate.isFinite,
                  date.start <= date.end else { return false }
        }
        if let destination {
            guard CloudDeliveryPlan.Destination(provider: destination.provider, accountHash: destination.accountHash) != nil,
                  origin == (destination.provider == .googleDrive ? "google" : "oneDrive") else { return false }
        }
        return true
    }

    func encoded() -> Data? {
        guard isValid else { return nil }
        return try? JSONEncoder().encode(self)
    }

    static func decode(_ data: Data) -> Self? {
        guard !data.isEmpty, data.count <= 8_192,
              let value = try? JSONDecoder().decode(Self.self, from: data), value.isValid else { return nil }
        return value
    }
}

enum GalleryFilterAvailability {
    static func profile(selected: UUID?, scope: String?, historicalScope: String?,
                        local: Set<UUID>, organizations: Set<UUID>, historical: Set<UUID>) -> Bool {
        guard let selected else { return true }
        if historicalScope == "local" { return historical.contains(selected) }
        if scope == "local" { return local.contains(selected) }
        if scope == "organization" { return organizations.contains(selected) }
        return false
    }

    static func destination(_ selected: CloudDeliveryPlan.Destination?,
                            connected: Set<CloudDeliveryPlan.Destination>) -> Bool {
        selected.map { connected.contains($0) } ?? true
    }

    static func dateLabel(_ filter: GalleryDateFilter?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let filter else { return "Data" }
        if calendar.isDate(filter.start, inSameDayAs: now) && calendar.isDate(filter.end, inSameDayAs: now) { return "Hoje" }
        func short(_ date: Date) -> String {
            let components = calendar.dateComponents([.day, .month, .year], from: date)
            return String(format: "%02d/%02d/%02d", components.day ?? 0,
                          components.month ?? 0, (components.year ?? 0) % 100)
        }
        let first = short(filter.start), last = short(filter.end)
        return calendar.isDate(filter.start, inSameDayAs: filter.end) ? first : first + " – " + last
    }
}
