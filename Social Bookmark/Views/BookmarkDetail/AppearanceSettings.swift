import SwiftUI

// MARK: - Appearance Models

enum ReaderFont: String, CaseIterable, Identifiable {
    case system = "System"
    case serif = "Serif"
    case mono = "Mono"
    case rounded = "Rounded"
    
    var id: String { rawValue }
    
    var design: Font.Design {
        switch self {
        case .system: return .default
        case .serif: return .serif
        case .mono: return .monospaced
        case .rounded: return .rounded
        }
    }
    
    var displayName: String {
        switch self {
        case .system: return LanguageManager.shared.localized("appearance.font.system")
        case .serif: return LanguageManager.shared.localized("appearance.font.serif")
        case .mono: return LanguageManager.shared.localized("appearance.font.mono")
        case .rounded: return LanguageManager.shared.localized("appearance.font.rounded")
        }
    }
}

enum ReaderTheme: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case sepia = "Sepia"
    case dark = "Dark"
    case black = "Black"
    
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return LanguageManager.shared.localized("appearance.theme.system")
        case .light: return LanguageManager.shared.localized("appearance.theme.light")
        case .sepia: return LanguageManager.shared.localized("appearance.theme.sepia")
        case .dark: return LanguageManager.shared.localized("appearance.theme.dark")
        case .black: return LanguageManager.shared.localized("appearance.theme.black")
        }
    }
    
    /// Sistem temasını geçerli ColorScheme'e göre açık veya koyu temaya çözer.
    func resolved(for colorScheme: ColorScheme) -> ReaderTheme {
        switch self {
        case .system:
            return colorScheme == .dark ? .dark : .light
        default:
            return self
        }
    }
    
    /// Seçili tema için SwiftUI araç çubuğu ve kontrollerinin kullanacağı renk şeması.
    func preferredColorScheme(for systemColorScheme: ColorScheme) -> ColorScheme {
        switch resolved(for: systemColorScheme) {
        case .light, .sepia: return .light
        case .dark, .black: return .dark
        case .system: return systemColorScheme
        }
    }
    
    var backgroundColor: Color {
        switch self {
        case .system: return Color(.systemBackground)
        case .light: return Color.white
        case .sepia: return Color(hex: "F8F1E3") // Warm paper color
        case .dark: return Color(hex: "1C1C1E") // System gray 6
        case .black: return Color.black
        }
    }
    
    var actionBarBackground: Color {
        switch self {
        case .system: return Color(.secondarySystemBackground)
        case .light: return Color.white
        case .sepia: return Color(hex: "F2E8D5")
        case .dark: return Color(hex: "242426")
        case .black: return Color(hex: "111111")
        }
    }
    
    var actionBarIconColor: Color {
        switch self {
        case .system: return .primary
        case .light, .sepia: return .black.opacity(0.75)
        case .dark, .black: return .white.opacity(0.88)
        }
    }
    
    var textColor: Color {
        switch self {
        case .system: return .primary
        case .light, .sepia: return .black.opacity(0.87)
        case .dark, .black: return .white.opacity(0.9)
        }
    }
    
    var secondaryTextColor: Color {
        switch self {
        case .system: return .secondary
        case .light, .sepia: return .black.opacity(0.6)
        case .dark, .black: return .white.opacity(0.6)
        }
    }
    
    var accentColor: Color {
        switch self {
        case .sepia: return Color(hex: "5D4037") // Brownish
        default: return .blue
        }
    }
}

// MARK: - Settings View

struct AppearanceSettingsView: View {
    var systemColorSchemeOverride: ColorScheme? = nil
    
    @Environment(\.colorScheme) private var environmentColorScheme
    @AppStorage("readerFont") private var selectedFont: ReaderFont = .serif
    @AppStorage("readerFontSize") private var fontSize: Double = 18
    @AppStorage("readerTheme") private var selectedTheme: ReaderTheme = .system
    
    private var resolvedSystemColorScheme: ColorScheme {
        systemColorSchemeOverride ?? environmentColorScheme
    }
    
    private var effectiveTheme: ReaderTheme {
        selectedTheme.resolved(for: resolvedSystemColorScheme)
    }
    
    private var effectiveColorScheme: ColorScheme {
        selectedTheme.preferredColorScheme(for: resolvedSystemColorScheme)
    }
    
    var body: some View {
        VStack(spacing: 20) {
            // Theme Selector
            HStack(spacing: 12) {
                ForEach(ReaderTheme.allCases) { theme in
                    VStack(spacing: 6) {
                        themeSwatch(for: theme)
                            .frame(width: 44, height: 44)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        selectedTheme == theme ? effectiveTheme.accentColor : Color.gray.opacity(0.35),
                                        lineWidth: selectedTheme == theme ? 2.5 : 1
                                    )
                            )
                            .overlay(
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(checkmarkColor(for: theme))
                                    .opacity(selectedTheme == theme ? 1 : 0)
                            )
                            .shadow(color: .black.opacity(0.1), radius: 2, x: 0, y: 1)
                        
                        Text(theme.displayName)
                            .font(.caption2)
                            .foregroundStyle(selectedTheme == theme ? effectiveTheme.textColor : effectiveTheme.secondaryTextColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.spring(response: 0.3)) {
                            selectedTheme = theme
                        }
                    }
                }
            }
            .padding(.horizontal)
            
            Divider()
                .overlay(effectiveTheme.secondaryTextColor.opacity(0.2))
            
            // Font Selector
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(ReaderFont.allCases) { font in
                        Text(font.displayName)
                            .font(.system(.callout, design: font.design))
                            .padding(.vertical, 8)
                            .padding(.horizontal, 16)
                            .background(
                                Capsule()
                                    .fill(selectedFont == font ? effectiveTheme.accentColor.opacity(0.15) : Color.clear)
                            )
                            .overlay(
                                Capsule()
                                    .stroke(selectedFont == font ? effectiveTheme.accentColor : effectiveTheme.secondaryTextColor.opacity(0.3), lineWidth: 1)
                            )
                            .foregroundStyle(effectiveTheme.textColor)
                            .onTapGesture {
                                withAnimation {
                                    selectedFont = font
                                }
                            }
                    }
                }
                .padding(.horizontal)
            }
            
            Divider()
                .overlay(effectiveTheme.secondaryTextColor.opacity(0.2))
            
            // Font Size
            HStack {
                Text("A")
                    .font(.footnote)
                Slider(value: $fontSize, in: 14...32, step: 1)
                    .tint(effectiveTheme.accentColor)
                Text("A")
                    .font(.title2)
            }
            .padding(.horizontal)
            .foregroundStyle(effectiveTheme.textColor)
        }
        .padding(.vertical, 24)
        .presentationDetents([.height(310)])
        .presentationDragIndicator(.visible)
        .presentationBackground(effectiveTheme.backgroundColor)
        .environment(\.colorScheme, effectiveColorScheme)
    }
    
    @ViewBuilder
    private func themeSwatch(for theme: ReaderTheme) -> some View {
        if theme == .system {
            ZStack {
                Circle()
                    .fill(Color.white)
                Circle()
                    .fill(Color(hex: "1C1C1E"))
                    .clipShape(
                        Rectangle()
                            .offset(x: 22)
                    )
            }
            .clipShape(Circle())
        } else {
            Circle()
                .fill(theme.backgroundColor)
        }
    }
    
    private func checkmarkColor(for theme: ReaderTheme) -> Color {
        if theme == .system {
            return effectiveTheme.accentColor
        }
        return theme.textColor
    }
}

#Preview {
    AppearanceSettingsView()
}
