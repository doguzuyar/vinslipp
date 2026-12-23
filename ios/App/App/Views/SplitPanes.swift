import SwiftUI

extension EnvironmentValues {
    /// True while the panes of the enclosing SplitPanes sit next to each other.
    @Entry var panesAreSideBySide = false
}

/// Two panes: side by side in a wide or short space, stacked in a tall one.
/// The views keep their identity when the space changes, so folding or turning an
/// iPhone Duo doesn't lose a scroll position, an open sheet or half typed text.
struct SplitPanes<Primary: View, Secondary: View>: View {
    /// Stacked, the first pane keeps its own height and the second gets the rest.
    var fitsPrimary = true
    /// Shows only the first pane.
    var isCollapsed = false
    @ViewBuilder let primary: Primary
    @ViewBuilder let secondary: Secondary

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// The room for both panes, measured as if the keyboard were closed. The keyboard would
    /// otherwise make a tall window look wide, or leave the arrangement too short for the
    /// second pane, and either way the field being typed in would lose its keyboard.
    @State private var fullSize = CGSize.zero

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        GeometryReader { geo in
            let sideBySide = !isCollapsed && (isPad ? horizontalSizeClass == .regular : fullSize.width > fullSize.height)
            let keyboardHeight = max(0, fullSize.height - geo.size.height)
            Group {
                if #available(iOS 27.1, *), !isPad {
                    // The system arrangement also moves both panes clear of the fold. Half open and
                    // upright, each pane gets its own half instead of the first keeping its height.
                    // With the keyboard over the lower half, both panes share the upper one.
                    let isFolded = !geo.reservedRegions(kind: .division).isEmpty
                    let isAboveFold = isFolded && !sideBySide && keyboardHeight > 0
                    ArrangementView {
                        primary
                            .splitArrangementFixedLayoutSize(horizontal: false, vertical: fitsPrimary && (!isFolded || isAboveFold))
                            .splitArrangementLayoutRatio(isCollapsed ? 1 : nil)
                    } secondary: {
                        secondary.safeAreaPadding(.bottom, isAboveFold ? 0 : keyboardHeight)
                    }
                    .arrangementViewStyle(.split.axes(sideBySide ? .horizontal : .vertical))
                    // In compact width the arrangement would hide the second pane when side by side.
                    .environment(\.horizontalSizeClass, sideBySide ? .regular : horizontalSizeClass)
                } else {
                    let layout = sideBySide
                        ? AnyLayout(HStackLayout(alignment: .top, spacing: 0))
                        : AnyLayout(VStackLayout(spacing: 0))
                    layout {
                        primary
                            .frame(width: sideBySide && isPad ? 400 : nil)
                        if sideBySide { Divider() }
                        if !isCollapsed { secondary.safeAreaPadding(.bottom, keyboardHeight) }
                    }
                }
            }
            .environment(\.panesAreSideBySide, sideBySide)
            .frame(width: geo.size.width, height: max(geo.size.height, fullSize.height), alignment: .top)
        }
        .background {
            Color.clear
                .onGeometryChange(for: CGSize.self) { $0.size } action: { fullSize = $0 }
                .ignoresSafeArea(.keyboard)
        }
    }
}

/// A chart or calendar with its filter bars, as the first pane beside or above a list.
struct ControlsPane<Chart: View, Bars: View>: View {
    @ViewBuilder let chart: Chart
    @ViewBuilder let bars: Bars
    @Environment(\.panesAreSideBySide) private var isSideBySide

    var body: some View {
        VStack(spacing: isSideBySide ? 8 : 0) {
            chart
            if isSideBySide { Spacer(minLength: 0) }
            bars
        }
    }
}

/// Centred content in two parts: one column on a tall phone, two panes where
/// there is width for them or a fold the column would sit on.
struct CenteredPanes<First: View, Second: View>: View {
    let spacing: CGFloat
    @ViewBuilder let first: First
    @ViewBuilder let second: Second
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var usesPanes: Bool {
        UIDevice.current.userInterfaceIdiom != .pad
            && (horizontalSizeClass == .regular || verticalSizeClass == .compact)
    }

    var body: some View {
        if usesPanes {
            SplitPanes(fitsPrimary: false) {
                CenteredPane(spacing: spacing, stackedAlignment: .bottom) { first }
            } secondary: {
                CenteredPane(spacing: spacing, stackedAlignment: .top) { second }
            }
        } else {
            VStack(spacing: spacing) {
                Spacer()
                first
                second
                Spacer()
            }
        }
    }
}

private struct CenteredPane<Content: View>: View {
    let spacing: CGFloat
    let stackedAlignment: Alignment
    @ViewBuilder let content: Content
    @Environment(\.panesAreSideBySide) private var isSideBySide

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: spacing) { content }
            ScrollView { VStack(spacing: spacing) { content } }
        }
        .padding(.vertical, spacing / 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isSideBySide ? .center : stackedAlignment)
    }
}
