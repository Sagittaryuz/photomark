import SwiftUI

enum SharedPhotoCatalogBuilder {
    static func make(personal: [StampProfile], organizations: [StampProfile], selectedID: UUID?,
                     currentUserID: String?, verified: Bool, organizationUserID: String?,
                     defaultProfileID: UUID? = nil, selectedOrganization: Bool = false) -> SharedPhotoCatalog {
        func name(_ profile: StampProfile) -> String {
            var scalars = String.UnicodeScalarView()
            scalars.append(contentsOf: profile.name.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 }.prefix(60))
            let cleaned = String(scalars)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "Sem nome" : cleaned
        }
        var profiles = personal.filter { $0.id != defaultProfileID }.map { SharedPhotoCatalog.Profile(id: $0.id, name: name($0), organizationOwnerUserID: nil) }
        if verified, let user = currentUserID, !user.isEmpty, user == organizationUserID {
            profiles += organizations.map {
                SharedPhotoCatalog.Profile(id: $0.id, name: name($0), organizationOwnerUserID: user)
            }
        }
        let maySelectOrganization = verified && currentUserID != nil && currentUserID == organizationUserID
        let owner = selectedOrganization ? currentUserID : nil
        let selected = (!selectedOrganization || maySelectOrganization) && profiles.contains { $0.id == selectedID && $0.organizationOwnerUserID == owner } ? selectedID : nil
        return SharedPhotoCatalog(profiles: profiles, selectedID: selected, selectedOwnerUserID: selected == nil ? nil : owner)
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
