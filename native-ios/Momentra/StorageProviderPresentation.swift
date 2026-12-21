import Foundation

/// One presentation order and provider identity for personal and business
/// selectors. Authentication and storage policies remain independent.
enum StorageProviderPresentation {
    static let providers: [CloudDeliveryPlan.Provider] = [.googleDrive, .oneDrive]

    static func title(_ provider: CloudDeliveryPlan.Provider) -> String {
        switch provider {
        case .googleDrive: return "Google Drive"
        case .oneDrive: return "OneDrive"
        }
    }

    static func asset(_ provider: CloudDeliveryPlan.Provider) -> String {
        switch provider {
        case .googleDrive: return "GoogleDriveMark"
        case .oneDrive: return "OneDriveMark"
        }
    }
}
