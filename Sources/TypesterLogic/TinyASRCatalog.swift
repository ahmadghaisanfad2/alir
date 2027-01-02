import Foundation

/// A language TinyASR can transcribe, and the pack that holds it.
public struct TinyASRLanguage: Identifiable, Equatable, Sendable {
    /// TinyASR's own code, read from the model files ("id", "ar-EG",
    /// "zh-Hans", "sr_latn"). Not always an ISO code.
    public let code: String
    public let name: String
    public let flag: String
    /// Catalog id of the model pack (see `TinyASRCatalog.packs`).
    public let packID: String

    public var id: String { code }
}

/// TinyASR model packs (Telegram, Apache 2.0): small CPU models that each know
/// one language or a few related ones. A recognition runs in exactly one
/// language, so the user picks languages and Alir finds the packs; with several
/// picked, `TinyASRLanguageSwitching` tells them apart.
///
/// Sizes and checksums come from the Hugging Face tree at `revision`; language
/// codes from the header of each model file. `en-fa` is not offered: English
/// and Persian have better packs of their own.
public enum TinyASRCatalog {
    static let repo = "TelegramMessenger/TinyASR"
    static let revision = "0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239"
    /// Local file names, the same in every pack folder.
    static let modelFileName = "model.tzf.gz"
    static let voiceDetectorFileName = "silero_vad.onnx.gz"

    public static let sourceURL = URL(string: "https://huggingface.co/\(repo)")!

    /// One installable model per pack, most relevant to Alir's users first.
    public static let packs: [LocalModel] = entries.map(\.model)

    /// Every language, by name.
    public static let languages: [TinyASRLanguage] = entries
        .flatMap(\.languages)
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    public static func isPack(_ id: String) -> Bool {
        languagesByPack[id] != nil
    }

    /// The pack's languages, its main one first.
    public static func languages(inPack id: String) -> [TinyASRLanguage] {
        languagesByPack[id] ?? []
    }

    public static func language(code: String) -> TinyASRLanguage? {
        languages.first { $0.code == code }
    }

    /// What a code sounds like: "ar-EG" and "ar" are both "ar", and spellings
    /// of one language are alike too. By ear only one of them can be in use.
    /// The two Kurdish languages are the exception: they do sound different.
    static func spokenLanguage(ofCode code: String) -> String {
        guard !code.hasPrefix("ku-") else { return code }
        return String(code.prefix { $0 != "-" && $0 != "_" })
    }

    /// Best match for a system language such as "pt-BR" or "zh-Hant-TW".
    public static func language(matching identifiers: [String]) -> TinyASRLanguage? {
        for identifier in identifiers {
            var parts = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" })
            while !parts.isEmpty {
                let candidate = parts.joined(separator: "-")
                if let exact = language(code: candidate) { return exact }
                parts.removeLast()
            }
            let base = identifier.prefix { $0 != "-" && $0 != "_" }
            if let variant = entries.flatMap(\.languages).first(where: { $0.code.hasPrefix("\(base)-") }) {
                return variant
            }
        }
        return nil
    }

    // MARK: Entries

    private struct Entry {
        let model: LocalModel
        let languages: [TinyASRLanguage]
    }

    private static let languagesByPack = Dictionary(
        uniqueKeysWithValues: entries.map { ($0.model.id, $0.languages) }
    )

    private static func pack(
        _ name: String,
        size: Int64,
        sha256: String,
        languages: [(code: String, name: String, flag: String)]
    ) -> Entry {
        let id = "tinyasr-\(name)"
        // "Arabic (Egypt)" and its siblings are one language in the summary.
        var names: [String] = []
        for language in languages {
            let base = language.name.components(separatedBy: " (")[0]
            if !names.contains(base) { names.append(base) }
        }
        let summary = names.inWords
        let manifest = LocalModelManifest(files: [
            file("\(name).tzf.gz", as: modelFileName, size: size, sha256: sha256),
            // In every pack, so a pack folder is complete on its own.
            file(
                voiceDetectorFileName,
                as: voiceDetectorFileName,
                size: 1_936_861,
                sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13"
            )
        ])
        let model = LocalModel(
            id: id,
            name: "TinyASR \(summary)",
            family: .tinyASR,
            manifest: manifest,
            memoryBytes: 150 << 20,
            minimumSystemMemoryBytes: 4 * LocalModelCatalog.gigabyte,
            comfortableSystemMemoryBytes: 4 * LocalModelCatalog.gigabyte,
            computeClass: .light,
            languageSummary: summary,
            highlightedLanguages: [],
            speed: 5,
            accuracy: 3,
            notes: "",
            sourceURL: sourceURL,
            license: "Apache 2.0"
        )
        return Entry(
            model: model,
            languages: languages.map {
                TinyASRLanguage(code: $0.code, name: $0.name, flag: $0.flag, packID: id)
            }
        )
    }

    private static func file(_ remote: String, as local: String, size: Int64, sha256: String) -> LocalModelFile {
        LocalModelFile(
            repo: repo,
            revision: revision,
            remotePath: "models/\(remote)",
            localPath: local,
            size: size,
            checksum: .sha256(sha256)
        )
    }

    private static let entries: [Entry] = [
        pack("id-ms", size: 31_307_736, sha256: "5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac", languages: [
            ("id", "Indonesian", "🇮🇩"),
            ("ms", "Malay", "🇲🇾")
        ]),
        pack("en-ru-uk", size: 33_400_935, sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53", languages: [
            ("en", "English", "🇺🇸"),
            ("ru", "Russian", "🇷🇺"),
            ("uk", "Ukrainian", "🇺🇦")
        ]),
        pack("ar", size: 31_288_180, sha256: "ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3", languages: [
            ("ar", "Arabic", "🇸🇦"),
            ("ar-EG", "Arabic (Egypt)", "🇪🇬"),
            ("ar-Levantine", "Arabic (Levant)", "🇯🇴"),
            ("ar-Gulf", "Arabic (Gulf)", "🇦🇪"),
            ("ar-IQ", "Arabic (Iraq)", "🇮🇶"),
            ("ar-MA", "Arabic (Morocco)", "🇲🇦"),
            ("ar-DZ", "Arabic (Algeria)", "🇩🇿"),
            ("ar-TN", "Arabic (Tunisia)", "🇹🇳"),
            ("ar-LY", "Arabic (Libya)", "🇱🇾"),
            ("ar-SD", "Arabic (Sudan)", "🇸🇩"),
            ("ar-YE", "Arabic (Yemen)", "🇾🇪"),
            ("ar-MR", "Arabic (Mauritania)", "🇲🇷")
        ]),
        pack("en-es-it-pt", size: 32_201_841, sha256: "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20", languages: [
            ("es", "Spanish", "🇪🇸"),
            ("it", "Italian", "🇮🇹"),
            ("pt", "Portuguese", "🇵🇹")
        ]),
        pack("fr-de", size: 32_274_593, sha256: "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226", languages: [
            ("fr", "French", "🇫🇷"),
            ("de", "German", "🇩🇪")
        ]),
        pack("zh", size: 37_248_428, sha256: "533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59", languages: [
            ("zh-Hans", "Chinese (Simplified)", "🇨🇳"),
            ("zh-Hant", "Chinese (Traditional)", "🇹🇼")
        ]),
        pack("yue", size: 39_728_127, sha256: "8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e", languages: [
            ("yue", "Cantonese", "🇭🇰")
        ]),
        pack("ja", size: 38_764_152, sha256: "a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7", languages: [
            ("ja", "Japanese", "🇯🇵"),
            ("ja-Hira", "Japanese (hiragana only)", "🇯🇵"),
            ("ja-Kana", "Japanese (katakana only)", "🇯🇵")
        ]),
        pack("ko", size: 37_771_646, sha256: "90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0", languages: [
            ("ko", "Korean", "🇰🇷")
        ]),
        pack("vi", size: 36_794_068, sha256: "57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe", languages: [
            ("vi", "Vietnamese", "🇻🇳")
        ]),
        pack("th-lo", size: 36_804_870, sha256: "0293cfe94a3a344c308365e348570427d6436f7bcc737da961d69eedc4c2b7d8", languages: [
            ("th", "Thai", "🇹🇭"),
            ("lo", "Lao", "🇱🇦")
        ]),
        pack("en-km", size: 30_127_841, sha256: "3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590", languages: [
            ("km", "Khmer", "🇰🇭")
        ]),
        pack("my", size: 35_838_550, sha256: "d0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce", languages: [
            ("my", "Burmese", "🇲🇲")
        ]),
        pack("hi-mr-ur", size: 31_845_582, sha256: "e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed", languages: [
            ("hi", "Hindi", "🇮🇳"),
            ("hi-Deva", "Hindi (Devanagari only)", "🇮🇳"),
            ("mr", "Marathi", "🇮🇳"),
            ("mr-Deva", "Marathi (Devanagari only)", "🇮🇳"),
            ("ur", "Urdu", "🇵🇰")
        ]),
        pack("bn", size: 35_834_382, sha256: "acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791", languages: [
            ("bn", "Bengali", "🇧🇩")
        ]),
        pack("gu-bn-pa-si-or-as", size: 38_290_793, sha256: "5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d", languages: [
            ("gu", "Gujarati", "🇮🇳"),
            ("pa", "Punjabi", "🇮🇳"),
            ("si", "Sinhala", "🇱🇰"),
            ("or", "Odia", "🇮🇳"),
            ("as", "Assamese", "🇮🇳")
        ]),
        pack("ta-te-kn-ml", size: 38_749_394, sha256: "650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853", languages: [
            ("ta", "Tamil", "🇮🇳"),
            ("te", "Telugu", "🇮🇳"),
            ("kn", "Kannada", "🇮🇳"),
            ("ml", "Malayalam", "🇮🇳")
        ]),
        pack("fa", size: 35_815_690, sha256: "88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f", languages: [
            ("fa", "Persian", "🇮🇷")
        ]),
        pack("he", size: 37_799_563, sha256: "dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365", languages: [
            ("he", "Hebrew", "🇮🇱")
        ]),
        pack("tr-az", size: 31_313_496, sha256: "8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78", languages: [
            ("tr", "Turkish", "🇹🇷"),
            ("az", "Azerbaijani", "🇦🇿")
        ]),
        pack("ku", size: 36_787_158, sha256: "142e1985f19571e75761fecd7d40d27d67f6c21090e4245cdebbb28205b08ae8", languages: [
            ("ku-Kurmanji", "Kurdish (Kurmanji)", "🌐"),
            ("ku-Sorani", "Kurdish (Sorani)", "🌐")
        ]),
        pack("nl-sv-no-da-is-af", size: 38_278_216, sha256: "f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234", languages: [
            ("nl", "Dutch", "🇳🇱"),
            ("sv", "Swedish", "🇸🇪"),
            ("no-Bokmål", "Norwegian (Bokmål)", "🇳🇴"),
            ("no-Nynorsk", "Norwegian (Nynorsk)", "🇳🇴"),
            ("da", "Danish", "🇩🇰"),
            ("is", "Icelandic", "🇮🇸"),
            ("af", "Afrikaans", "🇿🇦")
        ]),
        pack("pl-cs-sk", size: 31_813_763, sha256: "66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd", languages: [
            ("pl", "Polish", "🇵🇱"),
            ("cs", "Czech", "🇨🇿"),
            ("sk", "Slovak", "🇸🇰")
        ]),
        pack("hu-fi-et", size: 37_774_766, sha256: "1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353", languages: [
            ("hu", "Hungarian", "🇭🇺"),
            ("fi", "Finnish", "🇫🇮"),
            ("et", "Estonian", "🇪🇪")
        ]),
        pack("lt-lv", size: 36_807_639, sha256: "908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991", languages: [
            ("lt", "Lithuanian", "🇱🇹"),
            ("lv", "Latvian", "🇱🇻")
        ]),
        pack("ro-sq", size: 36_809_390, sha256: "3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91", languages: [
            ("ro", "Romanian", "🇷🇴"),
            ("sq", "Albanian", "🇦🇱")
        ]),
        pack("el", size: 35_845_004, sha256: "d3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361", languages: [
            ("el", "Greek", "🇬🇷")
        ]),
        pack("bg-sr-hr-bs-sl-mk", size: 36_792_910, sha256: "5a0818f88129b4ca15a6e5684901329a056661d9b8b8025d69ac8bb242d9d189", languages: [
            ("bg", "Bulgarian", "🇧🇬"),
            ("sr", "Serbian (Cyrillic)", "🇷🇸"),
            ("sr_latn", "Serbian (Latin)", "🇷🇸"),
            ("hr", "Croatian", "🇭🇷"),
            ("bs", "Bosnian", "🇧🇦"),
            ("sl", "Slovenian", "🇸🇮"),
            ("mk", "Macedonian", "🇲🇰")
        ]),
        pack("be", size: 36_771_925, sha256: "550c75a2e67f7d9a8f9a294a30d174ea3d4e6823035ce7905581f034c406f744", languages: [
            ("be", "Belarusian", "🇧🇾")
        ]),
        pack("ka-hy", size: 36_813_389, sha256: "28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b", languages: [
            ("ka", "Georgian", "🇬🇪"),
            ("hy", "Armenian", "🇦🇲")
        ]),
        pack("kk-ky", size: 37_766_858, sha256: "9af0bc3bb49824d7c5e02a9f81118b19d5d8984af75479a8ab18e8e0ccc7bd12", languages: [
            ("kk", "Kazakh", "🇰🇿"),
            ("ky", "Kyrgyz", "🇰🇬")
        ]),
        pack("uz", size: 34_192_838, sha256: "28593eb4d94907077162a508c3953913e25ee1ae7e1c49888812e86e4a955546", languages: [
            ("uz-Latn", "Uzbek (Latin)", "🇺🇿"),
            ("uz-Latin-Russian", "Uzbek (Latin, with Russian)", "🇺🇿"),
            ("uz-Cyrl", "Uzbek (Cyrillic)", "🇺🇿")
        ]),
        pack("tg", size: 36_742_394, sha256: "362f72d70df36b7c7dfeb78b440165d2c3035468dcb39eed0997aa371ebe2f69", languages: [
            ("tg", "Tajik", "🇹🇯")
        ]),
        pack("tk", size: 36_778_359, sha256: "17c8a03f92f6a80f3d20536fea81b685b8fe801f7b2226c767cf0f27fb27c967", languages: [
            ("tk", "Turkmen", "🇹🇲")
        ]),
        pack("tt-ba", size: 37_754_681, sha256: "3417ec872ce7cd9fff0935534a01d788d05b66d5c3e1b6c84f2b46d020442052", languages: [
            ("tt", "Tatar", "🌐"),
            ("ba", "Bashkir", "🌐")
        ]),
        pack("mn", size: 36_715_471, sha256: "4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295", languages: [
            ("mn", "Mongolian", "🇲🇳")
        ]),
        pack("am", size: 36_730_123, sha256: "51a75b6df8bdc1b1d220015c5a9849499dfe63b8e1c59b7e9d4fa5777f6bb827", languages: [
            ("am", "Amharic", "🇪🇹")
        ])
    ]
}

public extension [String] {
    /// "Indonesian, English, and Arabic"
    var inWords: String {
        formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }
}
