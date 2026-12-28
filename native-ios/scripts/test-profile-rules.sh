#!/bin/bash
# Exercise the actual rule engine with CoreLocation on the macOS runner, without a simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/Sources/Momentra" "$tmp/Tests/ProfileTests"
cat > "$tmp/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "LocationChecks", platforms: [.macOS(.v14)], targets: [
    .target(name: "Momentra"), .testTarget(name: "ProfileTests", dependencies: ["Momentra"])
])
SWIFT
{
    echo 'import SwiftUI'
    echo 'import CoreLocation'
    sed -n '/^struct ProfileArea:/,/^struct ProfileLocationScopeRepairView:/{ /struct ProfileLocationScopeRepairView:/!p; }' Momentra/ProfileLocationRules.swift
} > "$tmp/Sources/Momentra/ProfileLocationRules.swift"
cp MomentraTests/ProfileLocationRulesTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/GalleryMotion.swift "$tmp/Sources/Momentra/"
cp MomentraTests/CameraGallerySwipeTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/GalleryMapWork.swift "$tmp/Sources/Momentra/"
cp MomentraTests/GalleryMapWorkTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/CapturePhotoLocation.swift "$tmp/Sources/Momentra/"
cp MomentraTests/CapturePhotoLocationTests.swift "$tmp/Tests/ProfileTests/"
{
    echo 'import Foundation'
    sed -n '/^struct GalleryDateFilter:/,/^enum GalleryDateSelection/{ /enum GalleryDateSelection/!p; }' Momentra/GalleryDateFilter.swift
} > "$tmp/Sources/Momentra/GalleryDateFilter.swift"
cp Momentra/GallerySharedFilters.swift "$tmp/Sources/Momentra/"
cp MomentraTests/GallerySharedFiltersTests.swift "$tmp/Tests/ProfileTests/"
{
    echo 'import Foundation'
    echo 'import CoreLocation'
    echo 'import CoreGraphics'
    echo 'import ImageIO'
    sed -n '/^enum PhotoMetadata {/,/^enum StampAddress {/{ /enum StampAddress {/!p; }' Momentra/StampRenderer.swift
} > "$tmp/Sources/Momentra/PhotoMetadata.swift"
cat > "$tmp/Sources/Momentra/PhotoMetadataStubs.swift" <<'SWIFT'
import CoreLocation
struct PhotoMetadataLayout { var showsInformation = false }
struct StampSnapshot { let gpsEnabled: Bool; let location: CLLocation?; let forecast: String?; let layout: PhotoMetadataLayout }
SWIFT
{
    echo 'import MapKit'
    sed -n '/^enum GalleryMapFraming {/,/^\/\/\/ The source/{ /^\/\/\/ The source/!p; }' Momentra/GalleryCaptureMap.swift
} > "$tmp/Sources/Momentra/GalleryMapFraming.swift"
cp scripts/{MapCaptureLocationMacTests,MapFramingMacTests}.swift "$tmp/Tests/ProfileTests/"
sed '/^#if canImport(AVFoundation)/,$d' Momentra/PhotoResolution.swift > "$tmp/Sources/Momentra/PhotoResolution.swift"
cp MomentraTests/PhotoResolutionTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/FrontCameraProbe.swift "$tmp/Sources/Momentra/"
cp MomentraTests/FrontCameraProbeTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/FrontCameraComparisonGeometry.swift "$tmp/Sources/Momentra/"
cp MomentraTests/FrontCameraComparisonGeometryTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/FrontCameraComparisonLease.swift "$tmp/Sources/Momentra/"
cp MomentraTests/FrontCameraComparisonLeaseTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/FrontCameraDeferredReport.swift "$tmp/Sources/Momentra/"
cp MomentraTests/FrontCameraDeferredReportTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/{DeferredPhotoJournal,DeferredPhotoCoordinator,DeferredPhotoOnce,DeferredPhotoRecipe,DeferredPhotoLocalStore,DeferredPhotoEditPolicy}.swift "$tmp/Sources/Momentra/"
cp MomentraTests/{DeferredPhotoJournalTests,DeferredPhotoCoordinatorTests,DeferredPhotoOnceTests,DeferredPhotoRecipeTests,DeferredPhotoLocalStoreTests,DeferredPhotoEditPolicyTests,DeferredPhotoBindingTests}.swift "$tmp/Tests/ProfileTests/"
{
    echo 'import Foundation'
    echo 'enum CloudBackgroundPolicy {'
    sed -n '/^    static func mayCancel(/,/^    }/p' Momentra/CloudBackgroundScheduler.swift
    echo '}'
} > "$tmp/Sources/Momentra/CloudBackgroundPolicy.swift"
cp MomentraTests/DeferredPhotoBackgroundPolicyTests.swift "$tmp/Tests/ProfileTests/"
# Verify photo information and locale formatting without reading a photo library.
cp Momentra/{PhotomarkLocalization,GalleryPhotoMetadata}.swift "$tmp/Sources/Momentra/"
cp MomentraTests/PhotomarkLocalizationTests.swift "$tmp/Tests/ProfileTests/"
# Exercise the actual HTTP client and the owner Drive flow with a synthetic transport.
cp Momentra/{BusinessAPIClient,BusinessGoogleDriveSetup,CloudDeliveryPlan,CloudFileFingerprint,GalleryPreviewQueue}.swift "$tmp/Sources/Momentra/"
cp Momentra/GalleryOriginalStore.swift "$tmp/Sources/Momentra/"
cp Momentra/GalleryOwnerManifestQueue.swift "$tmp/Sources/Momentra/"
cp Momentra/GalleryOwnerFavoriteKey.swift "$tmp/Sources/Momentra/"
cp MomentraTests/{BusinessAPIClientTests,BusinessGoogleDriveSetupTests}.swift "$tmp/Tests/ProfileTests/"
cp MomentraTests/GalleryPreviewQueueTests.swift "$tmp/Tests/ProfileTests/"
cp MomentraTests/GalleryOwnerManifestQueueTests.swift "$tmp/Tests/ProfileTests/"
cp MomentraTests/GalleryOwnerFavoriteKeyTests.swift "$tmp/Tests/ProfileTests/"
{
    echo 'import Foundation'
    sed -n '/^struct BusinessGalleryScope:/,/^@MainActor final class GalleryOrganizationActions/{ /@MainActor final class GalleryOrganizationActions/!p; }' Momentra/BusinessGalleryScope.swift
} > "$tmp/Sources/Momentra/BusinessGalleryScope.swift"
cp MomentraTests/BusinessGalleryScopeTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/{BusinessPhotoLibraryPreference,StorageProviderPresentation}.swift "$tmp/Sources/Momentra/"
cp MomentraTests/BusinessStoragePreferenceTests.swift "$tmp/Tests/ProfileTests/"
{
    echo 'import Foundation'
    echo 'enum BusinessIdentity { enum IdentityError: Error { case signedOut } }'
    sed -n '/^@MainActor enum BusinessTokenBinding {/,/^}/p' Momentra/BusinessIdentity.swift
} > "$tmp/Sources/Momentra/BusinessTokenBinding.swift"
cp MomentraTests/BusinessTokenBindingTests.swift "$tmp/Tests/ProfileTests/"
# Exercise the real scoped profile store with isolated UserDefaults suites.
cp Momentra/{StampLayout,StampProfilesStore,CloudStorageIdentity}.swift "$tmp/Sources/Momentra/"
cp MomentraTests/CameraProfileCycleTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/CameraAwakePolicy.swift "$tmp/Sources/Momentra/"
cp MomentraTests/CameraAwakePolicyTests.swift "$tmp/Tests/ProfileTests/"
{
    echo 'import Foundation'
    sed -n '/^enum LockedCameraLaunchRoute {/,/^}/p' Momentra/MomentraCaptureIntent.swift
    sed -n '/^enum LockedCameraCapturePolicy {/,/^}/p' Momentra/MomentraCaptureIntent.swift
} > "$tmp/Sources/Momentra/LockedCameraLaunchRoute.swift"
cp MomentraTests/LockedCameraLaunchRouteTests.swift "$tmp/Tests/ProfileTests/"
# Exercise the production review journal and scoped capture indexes on macOS;
# these fixtures use generated JPEGs and never read the photo library.
cp Momentra/{LockedCaptureMetadata,LockedCaptureProfileIndex,LockedCaptureReviewStore,PhotoProfileIndex,CloudArchiveJournal,CloudArchiveFilename,BusinessArchiveJournal}.swift "$tmp/Sources/Momentra/"
cp Momentra/GalleryMapIndex.swift scripts/GalleryMapStoreMacStubs.swift "$tmp/Sources/Momentra/"
{
    echo 'import Foundation'
    echo 'import CoreLocation'
    sed -n '/^struct GalleryMapMarker:/,/^private struct GalleryMapPin:/{ /private struct GalleryMapPin:/!p; }' Momentra/GalleryCaptureMap.swift
} > "$tmp/Sources/Momentra/GalleryMapMarker.swift"
{
    echo 'import Foundation'
    echo 'import CoreLocation'
    echo 'enum GalleryMapAreaFixture {'
    sed -n '/^    static func photos(in markers:/,/^    private func nearbyStrip/{ /private func nearbyStrip/!p; }' Momentra/GalleryCaptureMap.swift
    echo '}'
} > "$tmp/Sources/Momentra/GalleryMapAreaFixture.swift"
cp scripts/GalleryMapStoreMacTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/BusinessVideoAccess.swift "$tmp/Sources/Momentra/"
cp Momentra/{BusinessCloudOnlyIndex,BusinessCloudOnlyCleaner,GalleryCaptureRead}.swift "$tmp/Sources/Momentra/"
cat > "$tmp/Sources/Momentra/GalleryCaptureReadStubs.swift" <<'SWIFT'
import Foundation
enum GoogleDriveArchive { enum ArchiveError: Error { case http(Int) } }
enum OneDriveArchive { enum Failure: Error { case http(Int) } }
enum CloudThumbnailCache { static func shareOriginal(root: URL, captureID: UUID) -> URL? { nil } }
SWIFT
cp scripts/LockedCaptureReviewMacTests.swift "$tmp/Tests/ProfileTests/"
cp MomentraTests/{BusinessArchiveJournalTests,BusinessCloudOnlyIndexTests,BusinessCloudOnlyCleanerTests}.swift "$tmp/Tests/ProfileTests/"
cp MomentraTests/BusinessVideoJournalTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/VideoExportOperation.swift "$tmp/Sources/Momentra/"
cp scripts/VideoExportOperationMacTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/BusinessMovieValidation.swift "$tmp/Sources/Momentra/"
cp scripts/BusinessMovieValidationMacTests.swift "$tmp/Tests/ProfileTests/"
swift test --package-path "$tmp" -Xswiftc -DFRONT_CAMERA_PROBE
