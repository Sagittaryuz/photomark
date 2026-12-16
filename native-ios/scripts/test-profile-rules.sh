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
    echo 'enum StampProfilesStore {'
    sed -n '/^    enum Scope:/,/^    struct ScopedProfile:/{ /struct ScopedProfile:/!p; }' Momentra/StampProfilesStore.swift
    echo '}'
    sed -n '/^struct ProfileArea:/,/^struct ProfileLocationScopeRepairView:/{ /struct ProfileLocationScopeRepairView:/!p; }' Momentra/ProfileLocationRules.swift
} > "$tmp/Sources/Momentra/ProfileLocationRules.swift"
cp MomentraTests/ProfileLocationRulesTests.swift "$tmp/Tests/ProfileTests/"
cp Momentra/GalleryMotion.swift "$tmp/Sources/Momentra/"
cp MomentraTests/CameraGallerySwipeTests.swift "$tmp/Tests/ProfileTests/"
sed '/^#if canImport(AVFoundation)/,$d' Momentra/PhotoResolution.swift > "$tmp/Sources/Momentra/PhotoResolution.swift"
cp MomentraTests/PhotoResolutionTests.swift "$tmp/Tests/ProfileTests/"
# Exercise the actual HTTP client and the owner Drive flow with a synthetic transport.
cp Momentra/{BusinessAPIClient,BusinessGoogleDriveSetup,CloudDeliveryPlan,CloudFileFingerprint,GalleryPreviewQueue}.swift "$tmp/Sources/Momentra/"
cp MomentraTests/{BusinessAPIClientTests,BusinessGoogleDriveSetupTests}.swift "$tmp/Tests/ProfileTests/"
swift test --package-path "$tmp"
