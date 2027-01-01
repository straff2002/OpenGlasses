import Foundation

/// Manages downloadable language packs for on-demand localization.
///
/// Bundled languages ship in Localizable.xcstrings. Additional languages can be downloaded
/// from GitHub and cached locally.
@MainActor
final class LocalizationManager: ObservableObject {

    static let shared = LocalizationManager()

    // MARK: - Types

    struct LanguagePack: Identifiable, Codable {
        let code: String
        let name: String
        let nativeName: String
        var isDownloaded: Bool
        var stringCount: Int

        var id: String { code }
    }

    enum DownloadState: Equatable {
        case idle
        case downloading(String) // language code
        case failed(String)      // error message
    }

    // MARK: - Published State

    @Published var downloadableLanguages: [LanguagePack] = []
    @Published var downloadState: DownloadState = .idle

    // MARK: - Constants

    /// Bundled language codes — these ship with the app in Localizable.xcstrings.
    static let bundledLanguages: Set<String> = [
        "en", "fr", "fr-CA", "es", "es-MX", "de", "it", "hu", "ko", "ja", "ar", "pt-BR", "pt-PT", "nl",
        "pl", "ru", "zh-Hans", "zh-Hant", "uk", "ur", "he", "cs", "hi", "sv", "da", "nb", "fi", "th",
        "id", "ms", "mi"
    ]

    /// Base URL for downloading translation JSON files from GitHub.
    ///
    /// Deliberately **not** on `PublicSite`: these files are read from the repository itself, not
    /// from the published site, so they do not move with the site's domain (Plan FY P0 item 7). The
    /// address keeps answering while the repository stays public. `PublicSiteGuardTests` allows
    /// this one line.
    private static let translationsBaseURL =
        "https://raw.githubusercontent.com/straff2002/OpenGlasses/main/OpenGlasses/Sources/Resources/Translations"

    /// All available downloadable languages with display metadata.
    private static let availableLanguages: [(code: String, name: String, nativeName: String, stringCount: Int)] = [
        ("ca", "Catalan", "Català", 28),
        ("el", "Greek", "Ελληνικά", 34),
        ("hr", "Croatian", "Hrvatski", 28),
        ("ro", "Romanian", "Română", 29),
        ("sk", "Slovak", "Slovenčina", 28),
        ("tr", "Turkish", "Türkçe", 34),
        ("vi", "Vietnamese", "Tiếng Việt", 28),
    ]

    /// Bundled language display info.
    static let bundledLanguageInfo: [(code: String, name: String, nativeName: String)] = [
        ("en", "English", "English"),
        ("fr", "French", "Français"),
        ("fr-CA", "French (Canada)", "Français (Canada)"),
        ("es", "Spanish", "Español"),
        ("es-MX", "Spanish (Mexico)", "Español (México)"),
        ("de", "German", "Deutsch"),
        ("it", "Italian", "Italiano"),
        ("hu", "Hungarian", "Magyar"),
        ("ko", "Korean", "한국어"),
        ("ja", "Japanese", "日本語"),
        ("ar", "Arabic", "العربية"),
        ("pt-BR", "Portuguese (Brazil)", "Português (Brasil)"),
        ("pt-PT", "Portuguese (Portugal)", "Português (Portugal)"),
        ("nl", "Dutch", "Nederlands"),
        ("pl", "Polish", "Polski"),
        ("ru", "Russian", "Русский"),
        ("zh-Hans", "Chinese (Simplified)", "简体中文"),
        ("zh-Hant", "Chinese (Traditional)", "繁體中文"),
        ("uk", "Ukrainian", "Українська"),
        ("ur", "Urdu", "اردو"),
        ("he", "Hebrew", "עברית"),
        ("cs", "Czech", "Čeština"),
        ("hi", "Hindi", "हिन्दी"),
        ("sv", "Swedish", "Svenska"),
        ("da", "Danish", "Dansk"),
        ("nb", "Norwegian", "Norsk bokmål"),
        ("fi", "Finnish", "Suomi"),
        ("th", "Thai", "ไทย"),
        ("id", "Indonesian", "Bahasa Indonesia"),
        ("ms", "Malay", "Bahasa Melayu"),
        ("mi", "Māori", "Te reo Māori"),
    ]

    // MARK: - Storage

    private let cacheDirectory: URL
    private let downloadedKey = "downloadedLanguageCodes"

    // MARK: - Init

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        cacheDirectory = appSupport.appendingPathComponent("LanguagePacks", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        loadLanguageList()
    }

    // MARK: - Public API

    /// Refresh the list of downloadable languages and their download status.
    func loadLanguageList() {
        let downloaded = downloadedLanguageCodes()
        downloadableLanguages = Self.availableLanguages.map { lang in
            LanguagePack(
                code: lang.code,
                name: lang.name,
                nativeName: lang.nativeName,
                isDownloaded: downloaded.contains(lang.code),
                stringCount: lang.stringCount
            )
        }
    }

    /// Download a language pack from GitHub.
    func downloadLanguage(_ code: String) async {
        downloadState = .downloading(code)

        let urlString = "\(Self.translationsBaseURL)/\(code).json"
        guard let url = try? EndpointPolicy.requireOpenable(urlString, for: .localizationCatalogDownload) else {
            downloadState = .failed(String(localized: "Language pack download is not available right now"))
            return
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)

            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                downloadState = .failed(String(localized: "Language pack not available (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0))"))
                return
            }

            // Validate it's valid JSON
            _ = try JSONSerialization.jsonObject(with: data)

            // Save to cache
            let filePath = cacheDirectory.appendingPathComponent("\(code).json")
            try data.write(to: filePath, options: .atomic)

            // Record as downloaded
            var codes = downloadedLanguageCodes()
            codes.insert(code)
            saveDownloadedLanguageCodes(codes)

            // Update UI
            if let index = downloadableLanguages.firstIndex(where: { $0.code == code }) {
                downloadableLanguages[index].isDownloaded = true
            }
            downloadState = .idle
        } catch {
            downloadState = .failed(error.localizedDescription)
        }
    }

    /// Remove a downloaded language pack.
    func removeLanguage(_ code: String) {
        let filePath = cacheDirectory.appendingPathComponent("\(code).json")
        try? FileManager.default.removeItem(at: filePath)

        var codes = downloadedLanguageCodes()
        codes.remove(code)
        saveDownloadedLanguageCodes(codes)

        if let index = downloadableLanguages.firstIndex(where: { $0.code == code }) {
            downloadableLanguages[index].isDownloaded = false
        }
    }

    /// Load translations for a given language code. Returns nil if not available.
    func translations(for code: String) -> [String: String]? {
        let filePath = cacheDirectory.appendingPathComponent("\(code).json")
        guard let data = try? Data(contentsOf: filePath),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return nil
        }
        return dict
    }

    /// Check if a language is available (bundled or downloaded).
    func isLanguageAvailable(_ code: String) -> Bool {
        Self.bundledLanguages.contains(code) || downloadedLanguageCodes().contains(code)
    }

    /// Total size of all downloaded language packs.
    func downloadedSize() -> String {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return "0 KB"
        }
        let totalBytes = files.compactMap { url -> Int? in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            return values?.fileSize
        }.reduce(0, +)

        if totalBytes < 1024 {
            return "\(totalBytes) B"
        } else if totalBytes < 1024 * 1024 {
            return "\(totalBytes / 1024) KB"
        } else {
            return String(format: "%.1f MB", Double(totalBytes) / 1_048_576.0)
        }
    }

    /// Download all available languages at once.
    func downloadAll() async {
        for lang in downloadableLanguages where !lang.isDownloaded {
            await downloadLanguage(lang.code)
            if case .failed = downloadState { return }
        }
    }

    /// Remove all downloaded language packs.
    func removeAll() {
        for lang in downloadableLanguages where lang.isDownloaded {
            removeLanguage(lang.code)
        }
    }

    // MARK: - Private

    private func downloadedLanguageCodes() -> Set<String> {
        let array = UserDefaults.standard.stringArray(forKey: downloadedKey) ?? []
        return Set(array)
    }

    private func saveDownloadedLanguageCodes(_ codes: Set<String>) {
        UserDefaults.standard.set(Array(codes).sorted(), forKey: downloadedKey)
    }
}
