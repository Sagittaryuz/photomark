import Foundation

private enum BusinessScopedDefaults {
    static func key(_ name: String, userID: String, organizationID: UUID) -> String? {
        guard !userID.isEmpty, userID.utf8.count <= 128,
              userID.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else { return nil }
        return "native.business.\(name).\(userID).\(organizationID.uuidString.lowercased())"
    }

    static func stored(_ name: String, userID: String, organizationID: UUID, defaults: UserDefaults) -> Bool? {
        guard let key = key(name, userID: userID, organizationID: organizationID) else { return nil }
        return defaults.object(forKey: key) as? Bool
    }

    static func set(_ value: Bool, name: String, userID: String, organizationID: UUID, defaults: UserDefaults) -> Bool {
        guard let key = key(name, userID: userID, organizationID: organizationID) else { return false }
        defaults.set(value, forKey: key)
        return true
    }
}

/// Independent device choices scoped to a person and organization.
enum BusinessPhotoLibraryPreference {
    static func stored(userID: String, organizationID: UUID, defaults: UserDefaults = .standard) -> Bool? {
        BusinessScopedDefaults.stored("photoLibraryCopy", userID: userID, organizationID: organizationID, defaults: defaults)
    }

    static func value(userID: String, organizationID: UUID, fallback: Bool, defaults: UserDefaults = .standard) -> Bool {
        stored(userID: userID, organizationID: organizationID, defaults: defaults) ?? fallback
    }

    @discardableResult static func set(_ value: Bool, userID: String, organizationID: UUID, defaults: UserDefaults = .standard) -> Bool {
        BusinessScopedDefaults.set(value, name: "photoLibraryCopy", userID: userID, organizationID: organizationID, defaults: defaults)
    }
}

enum BusinessAppCopyPreference {
    static func value(userID: String, organizationID: UUID, defaults: UserDefaults = .standard) -> Bool {
        BusinessScopedDefaults.stored("appCopy", userID: userID, organizationID: organizationID, defaults: defaults) ?? true
    }

    @discardableResult static func set(_ value: Bool, userID: String, organizationID: UUID, defaults: UserDefaults = .standard) -> Bool {
        BusinessScopedDefaults.set(value, name: "appCopy", userID: userID, organizationID: organizationID, defaults: defaults)
    }
}

enum BusinessDeviceCapturePolicy {
    struct Decision: Equatable {
        let saveToPhotos: Bool
        let keepDeviceCopy: Bool?
        let expectsPersonalQueue: Bool?
        let expectsPhotoLibraryCopy: Bool?
    }

    static func freeze(userID: String, organizationID: UUID, keepOriginal: Bool,
                       personalDestinations: Bool, personalPhotosFallback: Bool,
                       defaults: UserDefaults = .standard) -> Decision {
        let photos = BusinessPhotoLibraryPreference.value(userID: userID, organizationID: organizationID,
                                                          fallback: personalPhotosFallback, defaults: defaults)
        let keep = !keepOriginal || BusinessAppCopyPreference.value(userID: userID, organizationID: organizationID, defaults: defaults)
        return .init(saveToPhotos: photos, keepDeviceCopy: keep ? nil : false,
                     expectsPersonalQueue: keep ? nil : personalDestinations,
                     expectsPhotoLibraryCopy: keep ? nil : photos)
    }
}
