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
