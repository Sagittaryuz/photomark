import Foundation

/// The Photos-library copy is a device setting, scoped to a verified person
/// and organization. It does not change the business upload or its journal.
enum BusinessPhotoLibraryPreference {
    private static func key(userID: String, organizationID: UUID) -> String? {
        guard !userID.isEmpty, userID.utf8.count <= 128,
              userID.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else { return nil }
        return "native.business.photoLibraryCopy.\(userID).\(organizationID.uuidString.lowercased())"
    }

    static func stored(userID: String, organizationID: UUID, defaults: UserDefaults = .standard) -> Bool? {
        guard let key = key(userID: userID, organizationID: organizationID) else { return nil }
        return defaults.object(forKey: key) as? Bool
    }

    static func value(userID: String, organizationID: UUID, fallback: Bool,
                      defaults: UserDefaults = .standard) -> Bool {
        stored(userID: userID, organizationID: organizationID, defaults: defaults) ?? fallback
    }

    @discardableResult
    static func set(_ value: Bool, userID: String, organizationID: UUID,
                    defaults: UserDefaults = .standard) -> Bool {
        guard let key = key(userID: userID, organizationID: organizationID) else { return false }
        defaults.set(value, forKey: key)
        return true
    }
}
