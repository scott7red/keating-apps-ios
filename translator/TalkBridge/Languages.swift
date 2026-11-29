import Foundation
import NaturalLanguage

/// The languages TalkBridge speaks. Chinese is split the way people actually speak it:
/// Mandarin as used in mainland China (Simplified characters), Mandarin as used in Taiwan
/// (Traditional characters) and Cantonese (Hong Kong, Traditional characters).
enum AppLanguage: String, CaseIterable, Identifiable, Codable {
    case english
    case spanish
    case portuguese
    case mandarinChina
    case mandarinTaiwan
    case cantonese
    case russian

    var id: String { rawValue }

    var name: String {
        switch self {
        case .english: return "English"
        case .spanish: return "Spanish"
        case .portuguese: return "Portuguese"
        case .mandarinChina: return "Chinese – Mandarin (China)"
        case .mandarinTaiwan: return "Chinese – Mandarin (Taiwan)"
        case .cantonese: return "Chinese – Cantonese"
        case .russian: return "Russian"
        }
    }

    var shortName: String {
        switch self {
        case .english: return "English"
        case .spanish: return "Spanish"
        case .portuguese: return "Portuguese"
        case .mandarinChina: return "Mandarin"
        case .mandarinTaiwan: return "Mandarin (TW)"
        case .cantonese: return "Cantonese"
        case .russian: return "Russian"
        }
    }

    var nativeName: String {
        switch self {
        case .english: return "English"
        case .spanish: return "Español"
        case .portuguese: return "Português"
        case .mandarinChina: return "普通话"
        case .mandarinTaiwan: return "國語"
        case .cantonese: return "廣東話"
        case .russian: return "Русский"
        }
    }

    var flag: String {
        switch self {
        case .english: return "🇺🇸"
        case .spanish: return "🇪🇸"
        case .portuguese: return "🇧🇷"
        case .mandarinChina: return "🇨🇳"
        case .mandarinTaiwan: return "🇹🇼"
        case .cantonese: return "🇭🇰"
        case .russian: return "🇷🇺"
        }
    }

    /// Locale for Apple's speech recognizer.
    var speechLocale: Locale {
        switch self {
        case .english: return Locale(identifier: "en-US")
        case .spanish: return Locale(identifier: "es-US")
        case .portuguese: return Locale(identifier: "pt-BR")
        case .mandarinChina: return Locale(identifier: "zh-CN")
        case .mandarinTaiwan: return Locale(identifier: "zh-TW")
        case .cantonese: return Locale(identifier: "zh-HK")
        case .russian: return Locale(identifier: "ru-RU")
        }
    }

    /// Fallback recognizer locales, tried in order when the first one isn't available on the device.
    var speechLocaleFallbacks: [Locale] {
        switch self {
        case .english: return [Locale(identifier: "en-GB")]
        case .spanish: return [Locale(identifier: "es-MX"), Locale(identifier: "es-ES")]
        case .portuguese: return [Locale(identifier: "pt-PT")]
        case .mandarinChina: return []
        case .mandarinTaiwan: return [Locale(identifier: "zh-CN")]
        case .cantonese: return [Locale(identifier: "yue-CN")]
        case .russian: return []
        }
    }

    /// BCP-47 language of the voice that reads translations aloud.
    var voiceLanguage: String {
        switch self {
        case .english: return "en-US"
        case .spanish: return "es-MX"
        case .portuguese: return "pt-BR"
        case .mandarinChina: return "zh-CN"
        case .mandarinTaiwan: return "zh-TW"
        case .cantonese: return "zh-HK"
        case .russian: return "ru-RU"
        }
    }

    /// What the translation engine needs: a language code, plus a script for Chinese.
    var translationCode: String {
        switch self {
        case .english: return "en"
        case .spanish: return "es"
        case .portuguese: return "pt"
        case .mandarinChina, .mandarinTaiwan, .cantonese: return "zh"
        case .russian: return "ru"
        }
    }

    var translationScript: String? {
        switch self {
        case .mandarinChina: return "Hans"
        case .mandarinTaiwan, .cantonese: return "Hant"
        default: return nil
        }
    }

    var translationRegion: String? {
        switch self {
        case .english: return "US"
        case .portuguese: return "BR"
        case .mandarinChina: return "CN"
        case .mandarinTaiwan, .cantonese: return "TW"
        default: return nil
        }
    }

    /// Text-recognition language for the camera.
    var textRecognitionLanguage: String {
        switch self {
        case .english: return "en-US"
        case .spanish: return "es-ES"
        case .portuguese: return "pt-BR"
        case .mandarinChina: return "zh-Hans"
        case .mandarinTaiwan, .cantonese: return "zh-Hant"
        case .russian: return "ru-RU"
        }
    }

    var nlLanguage: NLLanguage {
        switch self {
        case .english: return .english
        case .spanish: return .spanish
        case .portuguese: return .portuguese
        case .mandarinChina: return .simplifiedChinese
        case .mandarinTaiwan, .cantonese: return .traditionalChinese
        case .russian: return .russian
        }
    }

    var isChinese: Bool { translationCode == "zh" }

    /// Two languages that sound the same to a listener (Mandarin China and Taiwan) count as one speaker.
    var spokenFamily: String {
        switch self {
        case .mandarinChina, .mandarinTaiwan: return "mandarin"
        default: return rawValue
        }
    }

    /// Languages tried when the app has to work out which language someone is speaking.
    static func detectionCandidates(mandarin: AppLanguage) -> [AppLanguage] {
        [.english, .spanish, .portuguese, mandarin, .cantonese, .russian]
    }

    static var allNLLanguages: [NLLanguage] {
        [.english, .spanish, .portuguese, .simplifiedChinese, .traditionalChinese, .russian]
    }

    /// Maps a detected written language to an app language (used by the camera).
    static func from(nl: NLLanguage) -> AppLanguage? {
        switch nl {
        case .english: return .english
        case .spanish: return .spanish
        case .portuguese: return .portuguese
        case .simplifiedChinese: return .mandarinChina
        case .traditionalChinese: return .mandarinTaiwan
        case .russian: return .russian
        default: return nil
        }
    }
}

/// User settings, stored in UserDefaults so both SwiftUI and the engines can read them.
enum Prefs {
    static let cameraTargetKey = "cameraTarget"
    static let mandarinRegionKey = "mandarinRegion"
    static let silenceKey = "silenceSeconds"
    static let speechRateKey = "speechRate"
    static let speakKey = "speakTranslations"
    static let noiseReductionKey = "noiseReduction"
    static let autoSwitchKey = "autoSwitchSpeakers"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            cameraTargetKey: AppLanguage.english.rawValue,
            mandarinRegionKey: AppLanguage.mandarinChina.rawValue,
            silenceKey: 0.7,
            speechRateKey: 0.52,
            speakKey: true,
            noiseReductionKey: true,
            autoSwitchKey: false,
        ])
    }

    static var mandarin: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: mandarinRegionKey) ?? "") ?? .mandarinChina
    }
    static var silenceSeconds: Double { max(0.35, min(2.0, UserDefaults.standard.double(forKey: silenceKey))) }
    static var speechRate: Float { Float(max(0.35, min(0.65, UserDefaults.standard.double(forKey: speechRateKey)))) }
    static var speakTranslations: Bool { UserDefaults.standard.bool(forKey: speakKey) }
    static var noiseReduction: Bool { UserDefaults.standard.bool(forKey: noiseReductionKey) }
    /// Off (default): the person whose turn it is is chosen with the switch button.
    static var autoSwitch: Bool { UserDefaults.standard.bool(forKey: autoSwitchKey) }
}
