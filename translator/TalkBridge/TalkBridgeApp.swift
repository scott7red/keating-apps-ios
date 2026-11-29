import SwiftUI

@main
struct TalkBridgeApp: App {
    init() {
        Prefs.registerDefaults()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            ConversationView()
                .tabItem { Label("Conversation", systemImage: "person.2.wave.2.fill") }
            CameraTranslateView()
                .tabItem { Label("Camera", systemImage: "camera.viewfinder") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .background(TranslationHosts())
    }
}

struct SettingsView: View {
    @AppStorage(Prefs.speakKey) private var speak = true
    @AppStorage(Prefs.speechRateKey) private var rate = 0.52
    @AppStorage(Prefs.silenceKey) private var silence = 0.7
    @AppStorage(Prefs.noiseReductionKey) private var noiseReduction = true
    @AppStorage(Prefs.autoSwitchKey) private var autoSwitch = false
    @AppStorage(Prefs.mandarinRegionKey) private var mandarinRaw = AppLanguage.mandarinChina.rawValue
    @AppStorage(Prefs.cameraTargetKey) private var cameraTargetRaw = AppLanguage.english.rawValue
    @State private var homeLanguage: AppLanguage = .english
    @State private var downloadStatus: String?
    @State private var downloading = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Switch speakers automatically", isOn: $autoSwitch)
                    Toggle("Read translations aloud", isOn: $speak)
                    VStack(alignment: .leading) {
                        Text("Voice speed")
                        Slider(value: $rate, in: 0.38...0.62) {
                            Text("Voice speed")
                        } minimumValueLabel: {
                            Image(systemName: "tortoise")
                        } maximumValueLabel: {
                            Image(systemName: "hare")
                        }
                    }
                    VStack(alignment: .leading) {
                        Text("Translate after a pause of \(silence, specifier: "%.1f") seconds")
                        Slider(value: $silence, in: 0.4...1.5, step: 0.1)
                    }
                    Toggle("Reduce background noise", isOn: $noiseReduction)
                    Picker("Mandarin speakers are from", selection: $mandarinRaw) {
                        Text("Mainland China (简体)").tag(AppLanguage.mandarinChina.rawValue)
                        Text("Taiwan (繁體)").tag(AppLanguage.mandarinTaiwan.rawValue)
                    }
                } header: {
                    Text("Conversation")
                } footer: {
                    Text("With automatic switching off, tap the big switch button when it's the other person's turn. ") + Text("A shorter pause makes translations faster; a longer one lets people finish their sentences. Noise reduction uses the iPhone's voice processing to filter out background sound. Changes apply the next time you tap Listen.")
                }

                Section {
                    Picker("Translate camera text to", selection: $cameraTargetRaw) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text("\(lang.flag) \(lang.name)").tag(lang.rawValue)
                        }
                    }
                } header: {
                    Text("Camera")
                }

                Section {
                    Picker("My language", selection: $homeLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text("\(lang.flag) \(lang.name)").tag(lang)
                        }
                    }
                    Button {
                        Task { await downloadLanguages() }
                    } label: {
                        HStack {
                            Text("Download all languages for offline use")
                            if downloading { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(downloading)
                    if let downloadStatus {
                        Text(downloadStatus).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Offline")
                } footer: {
                    Text("Translation runs on your iPhone. iOS asks once to download each language pair; after that, translation works without internet. For speech recognition without internet, add the languages in Settings > General > Keyboard > Dictation Languages.")
                }

                Section {
                    LabeledContent("Languages", value: "English, Spanish, Portuguese, Mandarin (China and Taiwan), Cantonese, Russian")
                    Text("Taiwanese Hokkien isn't supported by Apple's on-device speech and translation engines, so TalkBridge offers Mandarin as spoken in Taiwan instead.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Your conversations and camera text are processed on your iPhone and are not stored or sent to us. If your iPhone can't recognize a language on the device, iOS uses Apple's speech recognition service for it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Translations can be wrong. Don't rely on them for medical, legal or safety decisions.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Link("Privacy policy", destination: URL(string: "https://keatingapps.com/privacy")!)
                    Link("Terms of use", destination: URL(string: "https://keatingapps.com/terms")!)
                    Link("Support", destination: URL(string: "https://keatingapps.com/support")!)
                } header: {
                    Text("About TalkBridge")
                } footer: {
                    Text("TalkBridge by Keating Apps LLC")
                }
            }
            .navigationTitle("Settings")
        }
    }

    private func downloadLanguages() async {
        downloading = true
        downloadStatus = "iOS will ask to download each language. Tap Download when it does."
        var failed: [String] = []
        for other in AppLanguage.allCases where other != homeLanguage {
            do {
                try await TranslationBroker.shared.prepare(from: homeLanguage, to: other)
            } catch {
                failed.append(other.shortName)
            }
        }
        downloading = false
        downloadStatus = failed.isEmpty ? "Languages are ready for offline translation." : "Not downloaded: \(failed.joined(separator: ", ")). You can try again any time."
    }
}
