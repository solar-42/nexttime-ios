import NextTimeReleaseCore
import SwiftUI

/// At accessibility sizes, keep the subtitle in the scrollable area even without a photo.
struct JournalListHeader<Actions: View>: View {
    let page: BannerPage
    let image: UIImage?
    let actions: Actions
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if let image {
            JournalBannerHeader(title: page.title, subtitle: page.subtitle, image: image, actions: actions)
                .journalCardRow()
        } else if textSize.isAccessibilitySize {
            JournalPageSubtitle(text: page.subtitle)
                .padding(.bottom, 10)
                .journalCardRow()
        }
    }
}

private struct JournalBannerHeader<Actions: View>: View {
    let title: String
    let subtitle: String
    let image: UIImage
    let actions: Actions
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.journalPalette) private var palette
    @State private var contrast: BannerContrast?
    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var coordinateSpace = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(BannerImage.aspectRatio, contentMode: .fit)
                .overlay {
                    Image(uiImage: image).resizable().scaledToFill().accessibilityHidden(true)
                }
                .clipped()
                .overlay {
                    GeometryReader { geometry in
                        ZStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title).font(JournalTitleFont.font)
                                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                                    .accessibilityAddTraits(.isHeader)
                                    .accessibilityIdentifier("banner-title")
                                if !textSize.isAccessibilitySize {
                                    Text(subtitle).font(.footnote)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .accessibilityIdentifier("banner-subtitle")
                                }
                            }
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.32), radius: 1, y: 1)
                            .padding(.horizontal, 16).padding(.bottom, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background {
                                let strong = accessibilityContrast == .increased || reduceTransparency
                                LinearGradient(colors: [.black.opacity(strong ? 0.86 : 0.56), .black.opacity(strong ? 0.95 : 0.76)],
                                               startPoint: .top, endPoint: .bottom)
                                    .overlay(alignment: .top) {
                                        LinearGradient(colors: [.clear, .black.opacity(strong ? 0.86 : 0.56)],
                                                       startPoint: .top, endPoint: .bottom)
                                            .frame(height: 68).offset(y: -68)
                                    }
                            }
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            HStack(spacing: 8) { actions }
                                .labelStyle(.iconOnly)
                                .font(.system(size: 18, weight: .medium))
                                .buttonStyle(BannerHeaderButtonStyle(contrast: contrast, viewport: geometry.size, space: coordinateSpace))
                                .padding(10)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        }
                        .coordinateSpace(name: coordinateSpace)
                    }
                }
                .clipped()
            if textSize.isAccessibilitySize {
                JournalPageSubtitle(text: subtitle)
                    .accessibilityIdentifier("banner-subtitle")
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(palette.paper)
            }
        }
        .accessibilityElement(children: .contain)
        .task(id: ObjectIdentifier(image)) {
            let image = image
            contrast = nil
            let result = await Task.detached(priority: .userInitiated) { BannerContrast(image: image) }.value
            guard !Task.isCancelled else { return }
            contrast = result
        }
    }
}

private struct BannerHeaderButtonStyle: ButtonStyle {
    let contrast: BannerContrast?
    let viewport: CGSize
    let space: UUID
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(width: 44, height: 44)
            .modifier(BannerLegibility(contrast: contrast, viewport: viewport, space: space))
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

private struct BannerSampleKey: Equatable {
    let image: UUID?
    let rect: CGRect
    let viewport: CGSize
    let increaseContrast: Bool
    let reduceTransparency: Bool
}

private struct BannerLegibility: ViewModifier {
    let contrast: BannerContrast?
    let viewport: CGSize
    let space: UUID
    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var frame: CGRect = .zero
    @State private var ink = BannerInk.fallback

    func body(content: Content) -> some View {
        let foreground: Color = ink.darkText ? .black : .white
        let backing: Color = ink.darkText ? .white : .black
        let strong = accessibilityContrast == .increased || reduceTransparency
        let opacity = strong ? 1 : max(0.32, ink.scrimOpacity)
        content
            .foregroundStyle(foreground)
            .background {
                Circle()
                    .fill(backing.opacity(opacity))
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(space))
            } action: { frame = $0 }
            .onChange(of: BannerSampleKey(image: contrast?.id, rect: frame, viewport: viewport,
                increaseContrast: accessibilityContrast == .increased, reduceTransparency: reduceTransparency), initial: true) { _, key in
                ink = contrast?.treatment(in: key.rect, viewport: key.viewport) ?? .fallback
            }
    }
}
