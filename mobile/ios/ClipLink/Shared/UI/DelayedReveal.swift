import SwiftUI

/// How long work may run before it gets an indicator. Quick work (decode,
/// read, a fast check) finishes first and never flashes one.
enum IndicatorDelay {
    static let seconds: Double = 0.5
}

/// Shows its content only after it has been on screen for `delay`. Put it
/// where an indicator would go while work runs: it stays invisible for quick
/// work and appears only for slow work, and disappears with the work.
struct DelayedReveal<Content: View>: View {
    private let delay: Double
    private let content: () -> Content

    @State private var shown = false

    init(delay: Double = IndicatorDelay.seconds, @ViewBuilder content: @escaping () -> Content) {
        self.delay = delay
        self.content = content
    }

    var body: some View {
        ZStack {
            Color.clear.frame(width: 0, height: 0)
            if shown { content() }
        }
        .task {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            if !Task.isCancelled { shown = true }
        }
    }
}

extension DelayedReveal where Content == ProgressView<EmptyView, EmptyView> {
    /// The plain system spinner, after the delay.
    init(delay: Double = IndicatorDelay.seconds) {
        self.init(delay: delay) { ProgressView() }
    }
}
