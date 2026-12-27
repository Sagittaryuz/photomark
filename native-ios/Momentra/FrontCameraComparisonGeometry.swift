import Foundation

// A geometric starting point for a supervised camera comparison, not proof
// that different capture pipelines produce identical framing or detail.
enum FrontCameraComparisonGeometry {
    static func fieldOfView(uncorrected: Double, corrected: Double, correctionEnabled: Bool) -> Double? {
        let selected = correctionEnabled ? corrected : uncorrected
        return selected.isFinite && selected > 0 && selected < 180 ? selected : nil
    }

    static func crop4x3(width: Int, height: Int, portrait: Bool) -> CGRect? {
        guard width > 0, height > 0, width <= Int.max / 4, height <= Int.max / 4 else { return nil }
        let cropWidth = min(width, height * (portrait ? 3 : 4) / (portrait ? 4 : 3))
        let cropHeight = min(height, width * (portrait ? 4 : 3) / (portrait ? 3 : 4))
        guard cropWidth > 0, cropHeight > 0 else { return nil }
        return CGRect(x: (width - cropWidth) / 2, y: (height - cropHeight) / 2,
                      width: cropWidth, height: cropHeight)
    }

    static func zoomMatchingHorizontalField(referenceDegrees: Double, referenceZoom: Double,
                                             candidateDegrees: Double, minimum: Double,
                                             maximum: Double) -> Double? {
        let values = [referenceDegrees, referenceZoom, candidateDegrees, minimum, maximum]
        guard values.allSatisfy(\.isFinite), referenceDegrees > 0, referenceDegrees < 180,
              candidateDegrees > 0, candidateDegrees < 180, referenceZoom > 0,
              minimum > 0, maximum >= minimum else { return nil }
        let reference = tan(referenceDegrees * .pi / 360)
        let candidate = tan(candidateDegrees * .pi / 360)
        let zoom = referenceZoom * candidate / reference
        guard zoom.isFinite, zoom >= minimum, zoom <= maximum else { return nil }
        return zoom
    }
}
