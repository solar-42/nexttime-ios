import SwiftUI
import UIKit

enum JournalAppearance: String, CaseIterable, Identifiable {
    static let key = "journalAppearance"
    case system, light, dark
    var id: Self { self }
    var title: String {
        switch self { case .system: "跟随系统"; case .light: "浅色"; case .dark: "深色" }
    }
    var colorScheme: ColorScheme? {
        switch self { case .system: nil; case .light: .light; case .dark: .dark }
    }
}

// Colors from the PWA journal stylesheet, adapted to the native controls.
enum JournalPalette: String, CaseIterable, Identifiable {
    static let key = "journalPalette"
    case moss, sea, rose, apricot
    var id: Self { self }
    var title: String {
        switch self { case .moss: "苔绿"; case .sea: "海盐蓝"; case .rose: "晚霞粉"; case .apricot: "暖杏" }
    }

    private var colors: (paper: Color, surface: Color, accent: Color, soft: Color) {
        let adaptive = Self.adaptive
        switch self {
        case .moss: return (adaptive(0xfaf8f4, 0x1d2420), adaptive(0xfffefa, 0x26312b), adaptive(0x35634f, 0xa6d9bc), adaptive(0xe5eee4, 0x324b3c))
        case .sea: return (adaptive(0xf1f6fa, 0x1b232b), adaptive(0xfffefa, 0x24323f), adaptive(0x35617e, 0xa8d4ef), adaptive(0xe5edf3, 0x334e63))
        case .rose: return (adaptive(0xfbf3f6, 0x291e26), adaptive(0xfffefa, 0x382934), adaptive(0x8c4f63, 0xefb5cb), adaptive(0xf3e6eb, 0x553746))
        case .apricot: return (adaptive(0xfcf5e9, 0x2b231c), adaptive(0xfffefa, 0x3a2f25), adaptive(0x855831, 0xf0c199), adaptive(0xf3e9d9, 0x533d2c))
        }
    }
    var paper: Color { colors.paper }
    var surface: Color { colors.surface }
    var accent: Color { colors.accent }
    var soft: Color { colors.soft }
    static let ink = adaptive(0x243530, 0xedf3ea)
    static let muted = adaptive(0x58665f, 0xbdc9be)
    static let line = adaptive(0xe2e4da, 0x3b4b41)
    static let onAccent = adaptive(0xffffff, 0x14251a)

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

extension EnvironmentValues {
    @Entry var journalPalette = JournalPalette.moss
}

extension View {
    func journalTabTitle<Actions: View>(_ title: String, subtitle: LocalizedStringKey? = nil, banner: UIImage? = nil, @ViewBuilder actions: () -> Actions) -> some View {
        modifier(JournalTabTitle(title: title, subtitle: subtitle, banner: banner, actions: actions()))
    }
    func journalTabTitle(_ title: String) -> some View {
        modifier(JournalTabTitle(title: title, subtitle: nil, actions: EmptyView()))
    }
    func journalBrowseList() -> some View {
        listStyle(.plain).journalList()
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .contentMargins(.top, 0, for: .scrollContent)
    }
    func journalList() -> some View { modifier(JournalListStyle()) }
    func journalRow() -> some View { modifier(JournalRowStyle()) }

    func journalCardRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }

    func journalCard(soft: Bool = false, border: Bool = true) -> some View {
        modifier(JournalCardStyle(soft: soft, border: border))
    }
}

private struct JournalTabTitle<Actions: View>: ViewModifier {
    let title: String
    let subtitle: LocalizedStringKey?
    var banner: UIImage? = nil
    let actions: Actions
    @Environment(\.journalPalette) private var palette

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                if banner == nil {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center, spacing: 12) {
                            Text(title)
                                .font(JournalTitleFont.font)
                                .foregroundStyle(JournalPalette.ink)
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .accessibilityAddTraits(.isHeader)
                                .layoutPriority(1)
                            Spacer(minLength: 0)
                            HStack(spacing: 8) { actions }
                                .labelStyle(.iconOnly)
                                .buttonStyle(JournalHeaderButtonStyle())
                                .font(.system(size: 18, weight: .medium))
                        }
                        if let subtitle { JournalPageSubtitle(text: subtitle) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 2).padding(.bottom, 12)
                    .background(palette.paper)
                }
            }
    }
}

private struct JournalHeaderButtonStyle: ButtonStyle {
    @Environment(\.journalPalette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(width: 44, height: 44)
            .foregroundStyle(palette.accent)
            .background(palette.surface, in: Circle())
            .overlay(Circle().strokeBorder(JournalPalette.line))
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

enum JournalTitleFont {
    static let font: Font = {
        for name in ["NotoSerifSC-Bold", "NotoSerifSC-Regular", "STSongti-SC-Bold", "SongtiSC-Bold"] {
            if UIFont(name: name, size: 57) != nil { return .custom(name, size: 57, relativeTo: .largeTitle) }
        }
        return .system(size: 57, weight: .bold, design: .serif)
    }()
}

private struct JournalListStyle: ViewModifier {
    @Environment(\.journalPalette) private var palette
    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).background { palette.paper.ignoresSafeArea() }
    }
}

private struct JournalRowStyle: ViewModifier {
    @Environment(\.journalPalette) private var palette
    func body(content: Content) -> some View {
        content.listRowBackground(palette.surface).listRowSeparatorTint(JournalPalette.line)
    }
}

private struct JournalCardStyle: ViewModifier {
    @Environment(\.journalPalette) private var palette
    let soft: Bool
    let border: Bool

    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: 20).fill(soft ? palette.soft : palette.surface)
        }
        .overlay {
            if border {
                RoundedRectangle(cornerRadius: 20).strokeBorder(JournalPalette.line).allowsHitTesting(false)
            }
        }
    }
}

struct JournalActionStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.journalPalette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(prominent ? JournalPalette.onAccent : palette.accent)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(prominent ? palette.accent : palette.surface, in: .rect(cornerRadius: 12))
            .overlay {
                if !prominent {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(palette.accent)
                        .allowsHitTesting(false)
                }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.5)
    }
}

struct JournalPageSubtitle: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(JournalPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct JournalBrowseHeading<Filters: View>: View {
    let searchPrompt: LocalizedStringKey
    @Binding var search: String
    @ViewBuilder var filters: Filters
    @Environment(\.journalPalette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .accessibilityHidden(true)
                TextField(searchPrompt, text: $search, prompt: Text(textSize.isAccessibilitySize ? "搜索" : searchPrompt))
                    .foregroundStyle(JournalPalette.ink)
                    .focused($searchFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { searchFocused = false }
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("清除搜索")
                }
            }
            .font(.body)
            .foregroundStyle(JournalPalette.muted)
            .padding(.leading, 12)
            .padding(.trailing, search.isEmpty ? 12 : 0)
            .frame(minHeight: 44)
            .background(palette.surface, in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(searchFocused ? palette.accent : JournalPalette.line)
                    .allowsHitTesting(false)
            }
            filters
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .journalCardRow()
    }
}

struct JournalFilterRow<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        layout { content }
    }
}

struct JournalFilterPicker: View {
    let title: String
    let options: [String]
    @Binding var selection: String
    @Environment(\.journalPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(JournalPalette.muted)
            Menu {
                Picker(title, selection: $selection) {
                    Text("全部\(title)").tag("")
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(selection.isEmpty ? "全部" : selection)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
                .font(.subheadline)
                .foregroundStyle(selection.isEmpty ? JournalPalette.ink : palette.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(selection.isEmpty ? palette.surface : palette.soft, in: .rect(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(JournalPalette.line).allowsHitTesting(false)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(title)
            .accessibilityValue(selection.isEmpty ? "全部" : selection)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct JournalEmptyCard<Actions: View>: View {
    let title: String
    let message: String
    let icon: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 10) {
            JournalGlyph(symbol: icon)
            Text(title).font(.title3.bold()).foregroundStyle(JournalPalette.ink)
                .accessibilityAddTraits(.isHeader)
            Text(message).font(.subheadline).foregroundStyle(JournalPalette.muted)
            actions.padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.vertical, 26)
        .journalCard()
    }
}

struct JournalGlyph: View {
    let symbol: String
    @Environment(\.journalPalette) private var palette
    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.medium))
            .foregroundStyle(palette.accent)
            .padding(11)
            .background(palette.soft, in: .rect(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

struct JournalDetailHeading: View {
    let label: String
    let title: String
    let metadata: String
    @Environment(\.journalPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(palette.accent)
            Text(title).font(.title2.bold()).foregroundStyle(JournalPalette.ink)
                .accessibilityAddTraits(.isHeader)
            if !metadata.isEmpty { Text(metadata).font(.subheadline).foregroundStyle(JournalPalette.muted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .journalCard(soft: true, border: false)
    }
}

struct BrowseSummary: View {
    let count: Int
    let hasFilters: Bool
    let clear: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Text("\(count) 场演出").monospacedDigit()
            .font(.subheadline)
            .foregroundStyle(JournalPalette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if hasFilters {
                Button("清除筛选", action: clear)
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .buttonStyle(.borderless)
            }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}
