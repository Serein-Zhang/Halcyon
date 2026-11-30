import SwiftUI

/// Content-sized navigation for settings. The rail keeps its identity while the page changes.
package struct CategoryTabs<Value: Hashable>: View {
    let title: String
    let options: [SegmentedControl<Value>.Option]
    @Binding var selection: Value

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Namespace private var viewportSpace
    @State private var contentFrame = CGRect.zero

    package init(
        _ title: String, options: [SegmentedControl<Value>.Option], selection: Binding<Value>
    ) {
        self.title = title
        self.options = options
        self._selection = selection
    }

    package var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    SlidingSelectionRail(
                        title: title, options: options, selection: $selection, contentWidth: true,
                        visibleBounds: CGRect(
                            x: -contentFrame.minX, y: 0,
                            width: viewport.size.width, height: 32))
                        .fixedSize(horizontal: true, vertical: false)
                        .background {
                            GeometryReader { content in
                                Color.clear.preference(
                                    key: CategoryTabFrameKey.self,
                                    value: content.frame(in: .named(viewportSpace)))
                            }
                        }
                }
                .coordinateSpace(name: viewportSpace)
                .onPreferenceChange(CategoryTabFrameKey.self) { contentFrame = $0 }
                .mask {
                    let overflow = CategoryTabOverflow(
                        contentFrame: contentFrame, viewportWidth: viewport.size.width)
                    // Alpha-only mask: no background color is painted over a material.
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(overflow.clippedLeft ? 0 : 1), location: 0),
                            .init(color: .black, location: overflow.fadeFraction),
                            .init(color: .black, location: 1 - overflow.fadeFraction),
                            .init(color: .black.opacity(overflow.clippedRight ? 0 : 1), location: 1),
                        ], startPoint: .leading, endPoint: .trailing)
                        // The overflow flags describe physical edges, including in RTL.
                        .environment(\.layoutDirection, .leftToRight)
                }
                .onAppear { reader.scrollTo(selection) }
                .onChange(of: selection) { value in
                    withAnimation(
                        surfaceIsActive && !reduceMotion ? DesignTokens.Motion.standard : nil
                    ) {
                        reader.scrollTo(value)
                    }
                }
                .onChange(of: viewport.size.width) { _ in reader.scrollTo(selection) }
                .onChange(of: contentFrame.width) { _ in reader.scrollTo(selection) }
            }
        }
        .frame(height: 32)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CategoryTabFrameKey: PreferenceKey {
    static let defaultValue = CGRect.zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

/// Physical clipping and fade geometry, independent of locale and scroll direction.
struct CategoryTabOverflow: Equatable {
    let clippedLeft: Bool
    let clippedRight: Bool
    let fadeFraction: CGFloat

    init(contentFrame: CGRect, viewportWidth: CGFloat) {
        guard viewportWidth.isFinite, viewportWidth > 0,
            !contentFrame.isNull, !contentFrame.isInfinite,
            contentFrame.width > 0
        else {
            clippedLeft = false
            clippedRight = false
            fadeFraction = 0
            return
        }
        clippedLeft = contentFrame.minX < -0.5
        clippedRight = contentFrame.maxX > viewportWidth + 0.5
        fadeFraction = min(16 / viewportWidth, 0.5)
    }
}
