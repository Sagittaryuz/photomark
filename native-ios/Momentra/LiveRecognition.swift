import AVFoundation
import Vision
import UIKit
import SwiftUI

final class LiveRecognitionEngine: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published private(set) var hit: LiveQRHit?
    @Published private(set) var text: String?
    @Published private(set) var available = true
    weak var preview: CameraStylePreviewRenderer?
    private var tracker = LiveQRTracker()
    private var textMisses = 0
    let queue = DispatchQueue(label: "br.com.momentra.recognition", qos: .utility)
    private let scanQueue = DispatchQueue(label: "br.com.momentra.recognition.scan", qos: .utility)
    private var qrEnabled = false
    private var textEnabled = false
    private var lastQR = Date.distantPast
    private var lastText = Date.distantPast
    private var tracking = false
    private var scanInFlight = false
    private var generation = 0
    private var previewFrame: ((CVPixelBuffer, CGFloat, Bool) -> Void)?

    func setPreviewFrameHandler(_ handler: @escaping (CVPixelBuffer, CGFloat, Bool) -> Void) {
        queue.async { self.previewFrame = handler }
    }

    func setEnabled(qr: Bool, text: Bool) {
        queue.async {
            guard self.qrEnabled != qr || self.textEnabled != text else { return }
            self.qrEnabled = qr
            self.textEnabled = text
            self.reset()
        }
    }

    private func reset() {
        generation += 1
        lastQR = .distantPast
        lastText = .distantPast
        tracking = false
        DispatchQueue.main.async {
            self.tracker = LiveQRTracker()
            self.hit = nil
            self.text = nil
            self.textMisses = 0
        }
    }

    func setUnavailable() {
        clear()
        DispatchQueue.main.async { self.available = false }
    }

    func clear() { queue.async { self.reset() } }

    @MainActor func dismiss(_ value: String) {
        tracker.dismiss(value)
        hit = tracker.current
    }

    @MainActor func open(_ value: String) {
        guard let url = tracker.destination(for: value) else { return }
        UIApplication.shared.open(url)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let rotation = connection.videoRotationAngle, mirrored = connection.isVideoMirrored
        previewFrame?(buffer, rotation, mirrored)
        guard (qrEnabled || textEnabled), !scanInFlight else { return }
        let now = Date()
        let qr = qrEnabled && now.timeIntervalSince(lastQR) >= (tracking ? 0.15 : 0.45)
        let text = textEnabled && now.timeIntervalSince(lastText) >= 1
        guard qr || text else { return }
        if qr { lastQR = now }
        if text { lastText = now }
        scanInFlight = true
        let requestGeneration = generation
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        scanQueue.async { [weak self] in
            let result = Self.recognize(buffer, qr: qr, text: text)
            self?.queue.async { [weak self] in
                guard let self else { return }
                self.scanInFlight = false
                guard self.generation == requestGeneration else { return }
                if qr { self.tracking = !result.codes.isEmpty }
                DispatchQueue.main.async {
                    if qr, let target = self.preview?.recognitionGeometry {
                        let hits = result.codes.compactMap { code -> LiveQRHit? in
                            guard let rect = LiveQRGeometry.project(code.rect, buffer: size, preview: target.size,
                                rotation: target.rotation - rotation, mirror: target.mirrored != mirrored) else { return nil }
                            return LiveQRHit(value: code.value, rect: rect)
                        }
                        self.tracker.update(hits)
                        if self.hit != self.tracker.current { self.hit = self.tracker.current }
                        if !hits.isEmpty, self.text != nil { self.text = nil }
                        if !hits.isEmpty { return }
                    }
                    if text, !self.tracker.suppressesText {
                        self.textMisses = result.text == nil ? self.textMisses + 1 : 0
                        if (result.text != nil || self.textMisses >= 3), self.text != result.text {
                            self.text = result.text
                        }
                    }
                }
            }
        }
    }

    private static func recognize(_ buffer: CVPixelBuffer, qr: Bool, text: Bool) -> (codes: [LiveQRHit], text: String?) {
        let barcode = VNDetectBarcodesRequest()
        barcode.symbologies = [.qr]
        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .fast
        textRequest.usesLanguageCorrection = false
        textRequest.minimumTextHeight = 0.025
        var requests: [VNRequest] = []
        if qr { requests.append(barcode) }
        if text { requests.append(textRequest) }
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
        do { try handler.perform(requests) } catch { return ([], nil) }
        let codes = (barcode.results ?? []).compactMap { observation -> LiveQRHit? in
            guard let value = observation.payloadStringValue, !value.isEmpty else { return nil }
            return LiveQRHit(value: value, rect: observation.boundingBox)
        }
        guard text else { return (codes, nil) }
        let lines = (textRequest.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { $0.topCandidates(1).first }
            .filter { $0.confidence >= 0.6 }
            .map(\.string)
        let value = lines.prefix(8).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (codes, value.count >= 3 ? String(value.prefix(1500)) : nil)
    }
}

struct LiveRecognitionBanner: View {
    @ObservedObject var engine: LiveRecognitionEngine
    let openText: (String) -> Void

    var body: some View {
        let qr = engine.hit
        if qr?.link == nil, let value = qr?.value ?? engine.text {
            Button {
                FotomarcoHaptics.play(.buttons)
                openText(value)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: qr != nil ? "qrcode" : "text.viewfinder")
                    Text(value.replacingOccurrences(of: "\n", with: " "))
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    Image(systemName: "doc.text")
                }
                .font(.subheadline.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 10)
                .foregroundStyle(.white).background(.black.opacity(0.78), in: Capsule())
            }.buttonStyle(.plain)
                .accessibilityLabel(qr != nil ? "Abrir conteúdo do QR Code" : "Selecionar texto detectado")
                .padding(.horizontal, 16).padding(.bottom, 6)
        }
    }
}

struct LiveQROverlay: View {
    @ObservedObject var engine: LiveRecognitionEngine
    let preview: CGRect
    let shutterTop: CGFloat
    let hasZoom: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let yellow = Color(red: 1, green: 0.83, blue: 0.05)

    var body: some View {
        if let hit = engine.hit, preview.width > 0 {
            LiveQRCorners()
                .stroke(yellow, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .frame(width: hit.rect.width, height: hit.rect.height)
                .position(x: hit.rect.midX, y: hit.rect.midY)
                .animation(reduceMotion ? nil : .linear(duration: 0.12), value: hit.rect)
                .id(hit.value)
                .frame(width: preview.width, height: preview.height)
                .clipped().position(x: preview.midX, y: preview.midY)
                .shadow(color: .black.opacity(0.23), radius: 1)
                .allowsHitTesting(false).accessibilityHidden(true)
            if let link = hit.link {
                HStack(spacing: 0) {
                    Button {
                        FotomarcoHaptics.play(.buttons)
                        engine.open(hit.value)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.right.square.fill")
                                .font(.system(size: 13, weight: .medium))
                            Text("Abrir com \(link.domain)")
                                .font(.system(size: 13, weight: .regular))
                                .lineLimit(1).truncationMode(.middle)
                        }
                        .padding(.leading, 14).frame(height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Abrir com \(link.domain)")
                    .accessibilityIdentifier("camera.qr.open")
                    Button {
                        FotomarcoHaptics.play(.buttons)
                        engine.dismiss(hit.value)
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .medium))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Dispensar QR Code")
                    .accessibilityIdentifier("camera.qr.dismiss")
                }
                .id(hit.value)
                .foregroundStyle(.black).buttonStyle(.plain)
                .background { Capsule().fill(yellow).frame(height: 30) }
                .frame(maxWidth: max(0, preview.width - 24))
                .position(LiveQRGeometry.capsuleCenter(preview: preview, shutterTop: shutterTop, hasZoom: hasZoom))
            }
        }
    }
}

private struct LiveQRCorners: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let arm = min(18, min(rect.width, rect.height) * 0.28)
        let radius = min(7, arm * 0.6)
        for dx: CGFloat in [-1, 1] {
            for dy: CGFloat in [-1, 1] {
                let x = dx > 0 ? rect.minX : rect.maxX
                let y = dy > 0 ? rect.minY : rect.maxY
                path.move(to: CGPoint(x: x + dx * arm, y: y))
                path.addArc(tangent1End: CGPoint(x: x, y: y),
                            tangent2End: CGPoint(x: x, y: y + dy * arm), radius: radius)
                path.addLine(to: CGPoint(x: x, y: y + dy * arm))
            }
        }
        return path
    }
}

struct RecognizedTextSelection: Identifiable {
    let id = UUID()
    let text: String
}

struct RecognizedTextSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SelectableTextView(text: text)
                .navigationTitle("Texto detectado")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Concluído") { dismiss() } }
        }
    }
}

private struct SelectableTextView: UIViewRepresentable {
    let text: String
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 20, left: 16, bottom: 20, right: 16)
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) { view.text = text }
}
