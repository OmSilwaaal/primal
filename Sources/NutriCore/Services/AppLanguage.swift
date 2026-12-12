import SwiftUI

/// The app's language, chosen in Settings (or during setup) independently of the iPhone's. "Automatic" follows the
/// iPhone. Text on screen switches at once; a few system-provided words (dates in some places, permission alerts)
/// follow after Avalon is reopened, because iOS reads the language when an app starts.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case spanish = "es"
    case chinese = "zh-Hans"
    case hindi = "hi"
    case arabic = "ar"
    case portuguese = "pt-BR"
    case russian = "ru"
    case japanese = "ja"
    case french = "fr"
    case german = "de"

    static let storageKey = "appLanguage"

    var id: String { rawValue }

    /// The language's own name, so anyone can find theirs.
    var nativeName: String {
        switch self {
        case .system: String(localized: "Automatic")
        case .english: "English"
        case .spanish: "Español"
        case .chinese: "中文（简体）"
        case .hindi: "हिन्दी"
        case .arabic: "العربية"
        case .portuguese: "Português"
        case .russian: "Русский"
        case .japanese: "日本語"
        case .french: "Français"
        case .german: "Deutsch"
        }
    }

    /// The name in the language currently showing (under the native name).
    var localizedName: String {
        guard self != .system else { return String(localized: "Same as your iPhone") }
        return AppLanguage.current.locale.localizedString(forIdentifier: rawValue) ?? nativeName
    }

    var locale: Locale { self == .system ? .autoupdatingCurrent : Locale(identifier: rawValue) }

    var isRightToLeft: Bool { self == .arabic }

    static var current: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .system
    }

    /// Saves the choice, and tells iOS so system text follows on the next launch.
    static func choose(_ language: AppLanguage) {
        UserDefaults.standard.set(language.rawValue, forKey: storageKey)
        if language == .system {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
        }
    }
}

extension View {
    /// Applies the chosen language (text and, for Arabic, right-to-left layout) to everything inside.
    func appLanguage(_ language: AppLanguage) -> some View {
        modifier(AppLanguageModifier(language: language))
    }
}

private struct AppLanguageModifier: ViewModifier {
    let language: AppLanguage

    func body(content: Content) -> some View {
        if language == .system {
            content
        } else {
            content
                .environment(\.locale, language.locale)
                .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
        }
    }
}

/// The language list: each language in its own words, the current one ticked. Used in Settings and setup.
struct LanguagePicker: View {
    @AppStorage(AppLanguage.storageKey) private var stored = AppLanguage.system.rawValue

    var body: some View {
        let current = AppLanguage(rawValue: stored) ?? .system
        VStack(spacing: 0) {
            ForEach(Array(AppLanguage.allCases.enumerated()), id: \.element) { i, language in
                Button {
                    Haptics.selection()
                    withAnimation(Motion.page) {
                        AppLanguage.choose(language)
                        stored = language.rawValue
                    }
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: language.nativeName).font(.ui(size: 16, weight: .semibold))
                                .foregroundColor(Mono.text)
                            if language != .english {
                                Text(verbatim: language.localizedName).font(.ui(size: 12)).foregroundColor(Mono.label)
                            }
                        }
                        Spacer()
                        if language == current {
                            Image(systemName: "checkmark").font(.ui(size: 14, weight: .bold)).foregroundColor(Mono.text)
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                    .padding(.vertical, 11)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) {
                    if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
                }
                .accessibilityAddTraits(language == current ? .isSelected : [])
            }
        }
    }
}

/// Settings → Language.
struct LanguageSettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            AppBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        Button { dismiss() } label: { Image(systemName: "chevron.left") }
                            .buttonStyle(.bentoRound)
                            .accessibilityLabel("Back")
                        Text("Language").font(.bentoTitle).foregroundColor(Mono.text)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                    }
                    LanguagePicker().bentoTile(padding: 16)
                    Text("Avalon's own screens switch now. Food names come from the USDA database and stay in English; a few system words follow the next time Avalon opens.")
                        .font(.ui(size: 12)).foregroundColor(Mono.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Bento.margin)
                .padding(.top, 8)
                .padding(.bottom, 100)
            }
        }
        .navigationBarHidden(true)
    }
}
