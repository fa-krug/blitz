import Foundation

/// The languages Qwen3-ASR takes as a hint, spelled as its prompt expects them.
enum QwenLanguage: String, CaseIterable, Identifiable, Sendable {
    case arabic = "Arabic", cantonese = "Cantonese", chinese = "Chinese", czech = "Czech"
    case danish = "Danish", dutch = "Dutch", english = "English", filipino = "Filipino"
    case finnish = "Finnish", french = "French", german = "German", greek = "Greek"
    case hindi = "Hindi", hungarian = "Hungarian", indonesian = "Indonesian", italian = "Italian"
    case japanese = "Japanese", korean = "Korean", macedonian = "Macedonian", malay = "Malay"
    case persian = "Persian", polish = "Polish", portuguese = "Portuguese", romanian = "Romanian"
    case russian = "Russian", spanish = "Spanish", swedish = "Swedish", thai = "Thai"
    case turkish = "Turkish", vietnamese = "Vietnamese"

    var id: Self { self }

    /// The hint for a locale such as `de-DE`; nil leaves the language to the model.
    init?(localeIdentifier: String) {
        let code = Locale(identifier: localeIdentifier).language.languageCode?.identifier
        guard let match = Self.allCases.first(where: { $0.code == code }) else { return nil }
        self = match
    }

    private var code: String {
        switch self {
        case .arabic: "ar"
        case .cantonese: "yue"
        case .chinese: "zh"
        case .czech: "cs"
        case .danish: "da"
        case .dutch: "nl"
        case .english: "en"
        case .filipino: "fil"
        case .finnish: "fi"
        case .french: "fr"
        case .german: "de"
        case .greek: "el"
        case .hindi: "hi"
        case .hungarian: "hu"
        case .indonesian: "id"
        case .italian: "it"
        case .japanese: "ja"
        case .korean: "ko"
        case .macedonian: "mk"
        case .malay: "ms"
        case .persian: "fa"
        case .polish: "pl"
        case .portuguese: "pt"
        case .romanian: "ro"
        case .russian: "ru"
        case .spanish: "es"
        case .swedish: "sv"
        case .thai: "th"
        case .turkish: "tr"
        case .vietnamese: "vi"
        }
    }
}
