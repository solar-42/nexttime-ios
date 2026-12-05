import SwiftUI

/// Shared header keeps the three pages aligned; absence of a banner is handled
/// by the normal journalTabTitle layout, without reserving any image space.
struct JournalBannerHeader<Actions: View>: View {
    let title: String
    let subtitle: LocalizedStringKey?
    let image: UIImage
    let actions: Actions
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.journalPalette) private var palette
    @State private var contrast: BannerContrast?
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
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .center, spacing: 12) {
                                Text(title)
                                    .font(JournalTitleFont.font)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                    .accessibilityAddTraits(.isHeader)
                                    .accessibilityIdentifier("banner-title")
                                    .layoutPriority(1)
                                    .modifier(BannerLegibility(contrast: contrast, viewport: geometry.size, space: coordinateSpace))
                                Spacer(minLength: 0)
                                HStack(spacing: 8) { actions }
                                    .labelStyle(.iconOnly)
                                    .font(.system(size: 18, weight: .medium))
                                    .buttonStyle(BannerHeaderButtonStyle(contrast: contrast, viewport: geometry.size, space: coordinateSpace))
                            }
                            Spacer(minLength: 0)
                            if let subtitle, !textSize.isAccessibilitySize {
                                Text(subtitle).font(.subheadline)
                                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.leading)
                                    .accessibilityIdentifier("banner-subtitle")
                                    .modifier(BannerLegibility(contrast: contrast, viewport: geometry.size, space: coordinateSpace))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 2).padding(.bottom, 12)
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                        .coordinateSpace(name: coordinateSpace)
                    }
                }
            if let subtitle, textSize.isAccessibilitySize {
                // Keep the image 16:9 and honor the full accessibility text size.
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
            .modifier(BannerLegibility(contrast: contrast, viewport: viewport, space: space, isButton: true))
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
    var isButton = false
    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var frame: CGRect = .zero
    @State private var ink = BannerInk.fallback

    func body(content: Content) -> some View {
        let foreground: Color = ink.darkText ? .black : .white
        let backing: Color = ink.darkText ? .white : .black
        let strong = accessibilityContrast == .increased || reduceTransparency
        let opacity = strong ? 1 : max(isButton ? 0.20 : 0, ink.scrimOpacity)
        content
            .foregroundStyle(foreground)
            .shadow(color: backing.opacity(0.45), radius: isButton ? 0 : 1, y: 1)
            .background {
                RoundedRectangle(cornerRadius: isButton ? 22 : 8)
                    .fill(backing.opacity(opacity))
                    .padding(isButton ? 0 : -4)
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
