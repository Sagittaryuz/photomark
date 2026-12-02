import SwiftUI

enum SharedPhotoCatalogBuilder {
    static func make(personal: [StampProfile], organizations: [StampProfile], selectedID: UUID,
                     currentUserID: String?, verified: Bool, organizationUserID: String?) -> SharedPhotoCatalog {
        func name(_ profile: StampProfile) -> String {
            var scalars = String.UnicodeScalarView()
            scalars.append(contentsOf: profile.name.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 }.prefix(60))
            let cleaned = String(scalars)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "Sem nome" : cleaned
        }
        var profiles = personal.map { SharedPhotoCatalog.Profile(id: $0.id, name: name($0), organizationOwnerUserID: nil) }
        if verified, let user = currentUserID, !user.isEmpty, user == organizationUserID {
            let personalIDs = Set(profiles.map(\.id))
            profiles += organizations.filter { !personalIDs.contains($0.id) }.map {
                SharedPhotoCatalog.Profile(id: $0.id, name: name($0), organizationOwnerUserID: user)
            }
        }
        return SharedPhotoCatalog(profiles: profiles, selectedID: profiles.contains(where: { $0.id == selectedID }) ? selectedID : nil)
    }
}

struct SharedPhotoCatalogPublisher: ViewModifier {
    let catalog: SharedPhotoCatalog

    func body(content: Content) -> some View {
        content.onChange(of: catalog, initial: true) { _, catalog in
            // There is deliberately no fallback to another installed app group.
            guard let root = try? SharedPhotoIntake.groupRoot() else { return }
            try? catalog.save(root: root)
        }
    }
}
