import AVFoundation
import NaturalLanguage
import SwiftUI
import UIKit
import VisionKit

/// Everything the camera has read, for the list view.
struct ScannedText: Identifiable, Equatable {
    let id: UUID
    var original: String
    var source: AppLanguage?
    var translation: String?
}

@MainActor
final class CameraModel: ObservableObject {
    @Published var items: [ScannedText] = []

    func upsert(_ item: ScannedText) {
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items[i] = item
        } else {
            items.append(item)
            if items.count > 60 { items.removeFirst(items.count - 60) }
        }
    }

    func remove(id: UUID) { items.removeAll { $0.id == id } }
}

/// Which languages the camera should read, with `first` given priority.
@MainActor
enum TextReading {
    static func recognitionLanguages(first: AppLanguage?) -> [String] {
        let supported = Set(DataScannerViewController.supportedTextRecognitionLanguages)
        var wanted: [String] = []
        if let first { wanted.append(first.textRecognitionLanguage) }
        for lang in [AppLanguage.english, .spanish, .portuguese, .russian, .mandarinChina, .mandarinTaiwan] {
            let code = lang.textRecognitionLanguage
            if !wanted.contains(code) { wanted.append(code) }
        }
        let usable = wanted.filter { supported.contains($0) }
        return usable.isEmpty ? ["en-US"] : usable
    }
}

struct LiveTextScanner: UIViewControllerRepresentable {
    let target: AppLanguage
    let readFirst: AppLanguage?
    let paused: Bool
    let model: CameraModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.text(languages: TextReading.recognitionLanguages(first: readFirst))],
            qualityLevel: .balanced,
            recognizesMultipleItems: true,
            isHighFrameRateTrackingEnabled: true,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: false,
            isHighlightingEnabled: false
        )
        scanner.delegate = context.coordinator
        context.coordinator.scanner = scanner
        context.coordinator.target = target
        DispatchQueue.main.async {
            if !paused { try? scanner.startScanning() }
        }
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.setTarget(target)
        if paused {
            if scanner.isScanning { scanner.stopScanning() }
        } else if !scanner.isScanning {
            try? scanner.startScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
        coordinator.removeAllLabels()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        weak var scanner: DataScannerViewController?
        var target: AppLanguage = .english
        let model: CameraModel
        private var labels: [UUID: PaddedLabel] = [:]
        private var texts: [UUID: String] = [:]
        private var translations: [String: (AppLanguage?, String?)] = [:]

        init(model: CameraModel) { self.model = model }

        func setTarget(_ newTarget: AppLanguage) {
            guard newTarget != target else { return }
            target = newTarget
            translations.removeAll()
            for (id, text) in texts { translate(id: id, text: text) }
        }

        func removeAllLabels() {
            labels.values.forEach { $0.removeFromSuperview() }
            labels.removeAll()
            texts.removeAll()
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems { handle(item) }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in updatedItems { handle(item) }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in removedItems {
                labels[item.id]?.removeFromSuperview()
                labels[item.id] = nil
                texts[item.id] = nil
                model.remove(id: item.id)
            }
        }

        private func handle(_ item: RecognizedItem) {
            guard case .text(let text) = item else { return }
            let transcript = text.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard transcript.count >= 2, transcript.rangeOfCharacter(from: .letters) != nil else { return }
            position(id: item.id, bounds: item.bounds)
            if texts[item.id] != transcript {
                texts[item.id] = transcript
                translate(id: item.id, text: transcript)
            }
        }

        private func translate(id: UUID, text: String) {
            let goal = target
            if let cached = translations[text] {
                show(id: id, text: text, source: cached.0, translation: cached.1)
                return
            }
            guard let source = Self.detectLanguage(text) else {
                show(id: id, text: text, source: nil, translation: nil)
                return
            }
            let sameLanguage = source == goal || (source.isChinese && goal.isChinese && source.translationScript == goal.translationScript)
            if sameLanguage {
                translations[text] = (source, nil)
                show(id: id, text: text, source: source, translation: nil)
                return
            }
            Task { @MainActor in
                let result = try? await TranslationBroker.shared.translate(text, from: source, to: goal)
                guard self.target == goal else { return }
                self.translations[text] = (source, result)
                if self.texts[id] == text {
                    self.show(id: id, text: text, source: source, translation: result)
                }
            }
        }

        private func show(id: UUID, text: String, source: AppLanguage?, translation: String?) {
            model.upsert(ScannedText(id: id, original: text, source: source, translation: translation))
            guard let label = labels[id] else { return }
            if let translation {
                label.text = translation
                label.isHidden = false
            } else {
                label.isHidden = true
            }
        }

        private func position(id: UUID, bounds: RecognizedItem.Bounds) {
            guard let container = scanner?.overlayContainerView else { return }
            let label: PaddedLabel
            if let existing = labels[id] {
                label = existing
            } else {
                label = PaddedLabel()
                label.isHidden = true
                container.addSubview(label)
                labels[id] = label
            }
            let tl = bounds.topLeft, tr = bounds.topRight, bl = bounds.bottomLeft, br = bounds.bottomRight
            let width = max(hypot(tr.x - tl.x, tr.y - tl.y), 24)
            let height = max(hypot(bl.x - tl.x, bl.y - tl.y), 14)
            let center = CGPoint(x: (tl.x + tr.x + bl.x + br.x) / 4, y: (tl.y + tr.y + bl.y + br.y) / 4)
            let angle = atan2(tr.y - tl.y, tr.x - tl.x)
            label.transform = .identity
            label.bounds = CGRect(x: 0, y: 0, width: width + 8, height: height + 4)
            label.center = center
            label.transform = CGAffineTransform(rotationAngle: angle)
            label.font = .systemFont(ofSize: max(10, min(height * 0.72, 30)), weight: .semibold)
        }

        static func detectLanguage(_ text: String) -> AppLanguage? {
            let recognizer = NLLanguageRecognizer()
            recognizer.languageConstraints = AppLanguage.allNLLanguages
            recognizer.processString(text)
            guard let dominant = recognizer.dominantLanguage else { return nil }
            let confidence = recognizer.languageHypotheses(withMaximum: 1)[dominant] ?? 0
            if text.count < 12 && confidence < 0.5 { return nil }
            return AppLanguage.from(nl: dominant)
        }
    }
}

/// A translation drawn over the text it replaces.
final class PaddedLabel: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.78)
        textColor = .white
        textAlignment = .center
        numberOfLines = 0
        adjustsFontSizeToFitWidth = true
        minimumScaleFactor = 0.25
        lineBreakMode = .byTruncatingTail
        layer.cornerRadius = 5
        layer.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.insetBy(dx: 4, dy: 1))
    }
}

struct CameraTranslateView: View {
    @AppStorage(Prefs.cameraTargetKey) private var targetRaw = AppLanguage.english.rawValue
    @State private var readFirst: AppLanguage? = nil
    @State private var paused = false
    @State private var showList = false
    @State private var access: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @StateObject private var model = CameraModel()

    private var target: AppLanguage { AppLanguage(rawValue: targetRaw) ?? .english }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Color.black.ignoresSafeArea()
                content
                controls
            }
            .navigationTitle("Camera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showList) { ScannedListView(model: model, target: target) }
            .task { await checkAccess() }
        }
    }

    @ViewBuilder private var content: some View {
        if !DataScannerViewController.isSupported {
            message("This iPhone can't read text from the camera. Live camera translation needs an iPhone XS or newer.")
        } else if access == .denied || access == .restricted {
            VStack(spacing: 14) {
                message("TalkBridge needs the camera to read text around you.")
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
            }
        } else if access == .authorized {
            LiveTextScanner(target: target, readFirst: readFirst, paused: paused, model: model)
                .id(readFirst?.rawValue ?? "auto")
                .ignoresSafeArea(edges: .bottom)
        } else {
            ProgressView().tint(.white)
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Menu {
                    Picker("Translate to", selection: $targetRaw) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text("\(lang.flag) \(lang.name)").tag(lang.rawValue)
                        }
                    }
                } label: {
                    Label("To: \(target.shortName)", systemImage: "character.bubble")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Menu {
                    Picker("Text is in", selection: $readFirst) {
                        Text("Any language").tag(AppLanguage?.none)
                        ForEach([AppLanguage.english, .spanish, .portuguese, .mandarinChina, .mandarinTaiwan, .russian]) { lang in
                            Text("\(lang.flag) \(lang.name)").tag(AppLanguage?.some(lang))
                        }
                    }
                } label: {
                    Label(readFirst.map { "From: \($0.shortName)" } ?? "From: Auto", systemImage: "text.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
            HStack(spacing: 10) {
                Button {
                    paused.toggle()
                } label: {
                    Label(paused ? "Resume" : "Freeze", systemImage: paused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.white)

                Button {
                    showList = true
                } label: {
                    Label("Show all text", systemImage: "list.bullet.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(30)
    }

    private func checkAccess() async {
        access = AVCaptureDevice.authorizationStatus(for: .video)
        if access == .notDetermined {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            access = granted ? .authorized : .denied
        }
    }
}

private struct ScannedListView: View {
    @ObservedObject var model: CameraModel
    let target: AppLanguage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.items.isEmpty {
                    Text("Point the camera at text. Everything it reads shows up here.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        if let translation = item.translation {
                            Text(translation)
                                .font(.body.weight(.semibold))
                                .textSelection(.enabled)
                        }
                        Text(item.original)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        if let source = item.source {
                            Text(item.translation == nil && source != target ? "\(source.name) · translating…" : source.name)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Text in view")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
