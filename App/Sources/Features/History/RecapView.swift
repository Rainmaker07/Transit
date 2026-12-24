import SwiftUI
import TransitKit

/// A week, month or year of trips as full-screen pages in the colours of the lines. Swipe, or tap the
/// right side for the next page and the left side for the one before.
struct RecapView: View {
    @Environment(TakenTripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var period: Recap.Period = .month
    /// How many periods back from the current one; nil for the latest that has trips.
    @State private var chosen: Int?
    @State private var page = 0
    @State private var content: TakenTripStore.RecapContent?
    @State private var poster: Image?

    private struct LoadKey: Hashable { var period: Recap.Period; var back: Int; var revision: Int }

    var body: some View {
        // Reading the trips redraws this when they change; the revision itself isn't observed.
        let today = Calendar.current.startOfDay(for: .now).timeIntervalSince1970
        let options = store.remembered("periods-\(period.rawValue)-\(today)") { Recap.periods(with: $0, period: period) }
        let back = chosen ?? options.first ?? 0
        let pages = content.map { RecapPage.pages(for: $0) } ?? []
        let current = pages.indices.contains(page) ? pages[page] : .map
        GeometryReader { safe in
            ZStack(alignment: .top) {
                current.background.ignoresSafeArea()
                if let content, !content.recap.isEmpty {
                    RecapPager(page: $page, pages: pages, content: content, insets: safe.safeAreaInsets, isCurrent: back == 0, poster: poster)
                        .ignoresSafeArea()
                } else if content != nil {
                    Text("No trips were ticked off here yet.")
                        .font(.title3.weight(.semibold)).foregroundStyle(current.ink)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(40)
                } else {
                    ProgressView().tint(current.ink).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                VStack(spacing: 0) {
                    RecapProgress(count: pages.count, current: page, ink: current.ink, background: current.background)
                        .frame(height: 24).padding(.horizontal, 26)
                    controls(options: options, back: back, ink: current.ink)
                }
                .padding(.top, 4)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .preferredColorScheme(current.isLight ? .light : .dark)
        .task(id: LoadKey(period: period, back: back, revision: store.revision)) {
            let made = await store.recap(period: period, containing: Self.date(period, back: back))
            guard !Task.isCancelled else { return }
            content = made
            poster = nil
            // The stretches are drawn from their start again on the map page.
            page = min(page, max(0, RecapPage.pages(for: made).count - 1))
            // Making the picture holds up the screen for a moment, so not while the map is being drawn.
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled, !made.recap.isEmpty else { return }
            poster = Self.picture(of: made)
        }
    }

    // MARK: Controls

    private func controls(options: [Int], back: Int, ink: Color) -> some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("closeRecap")
            Spacer()
            Menu {
                Picker("Period", selection: Binding(get: { period }, set: { period = $0; chosen = nil; page = 0 })) {
                    ForEach(Recap.Period.allCases) { Text($0.title).tag($0) }
                }
                Picker("When", selection: Binding(get: { back }, set: { chosen = $0; page = 0 })) {
                    ForEach(options, id: \.self) { Text(Self.title(period, of: Self.date(period, back: $0))).tag($0) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(Self.title(period, of: Self.date(period, back: back)))
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("recapPeriod")
            Spacer()
            Group {
                if let poster {
                    ShareLink(item: poster, preview: SharePreview("My Flink recap", image: poster)) {
                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Share")
                    .accessibilityIdentifier("shareRecap")
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
            }
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(ink)
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
    }

    // MARK: Helpers

    static func date(_ period: Recap.Period, back: Int) -> Date {
        // From the start of the period: a month before the 31st isn't always the month before.
        let start = Calendar.current.dateInterval(of: period.component, for: .now)?.start ?? .now
        return Calendar.current.date(byAdding: period.component, value: -back, to: start) ?? start
    }

    /// "December 2026", "14 – 20 Dec", "2026"
    nonisolated static func title(_ period: Recap.Period, of date: Date) -> String {
        switch period {
        case .year: return date.formatted(.dateTime.year())
        case .month: return date.formatted(.dateTime.month(.wide).year())
        case .week:
            guard let week = Calendar.current.dateInterval(of: .weekOfYear, for: date) else { return "" }
            let last = week.end.addingTimeInterval(-1)
            let day = Date.FormatStyle.dateTime.day().month(.abbreviated)
            let sameMonth = Calendar.current.isDate(week.start, equalTo: last, toGranularity: .month)
            return "\(sameMonth ? week.start.formatted(.dateTime.day()) : week.start.formatted(day)) – \(last.formatted(day))"
        }
    }

    private static func picture(of content: TakenTripStore.RecapContent) -> Image? {
        let renderer = ImageRenderer(content: RecapPoster(content: content).frame(width: 341, height: 600)
            .environment(\.colorScheme, .dark))
        renderer.scale = 3
        return renderer.uiImage.map { Image(uiImage: $0) }
    }
}

/// The pages next to each other, moved by swipes and taps. A view of its own, so that a finger moving over
/// it redraws the pages' places and nothing else.
private struct RecapPager: View {
    @Binding var page: Int
    let pages: [RecapPage]
    let content: TakenTripStore.RecapContent
    let insets: EdgeInsets
    let isCurrent: Bool
    let poster: Image?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { full in
            let size = full.size
            // The pages are drawn for a screen of this size and scaled to the real one, so that nothing
            // has to be cut off on a small phone.
            let scale = min(size.width / 393, size.height / 790)
            ZStack(alignment: .topLeading) {
                ForEach(Array(pages.enumerated()), id: \.element) { index, item in
                    // Only the page on show and its neighbours.
                    if abs(index - page) <= 1 {
                        RecapPageView(page: item, content: content, active: index == page, isCurrent: isCurrent,
                                      top: (insets.top + 84) / scale, bottom: max(insets.bottom, 16) / scale, poster: poster)
                            .frame(width: size.width / scale, height: size.height / scale)
                            .scaleEffect(scale, anchor: .topLeading)
                            .frame(width: size.width, height: size.height, alignment: .topLeading)
                            .background(item.background)
                            .clipped()
                            .offset(x: CGFloat(index - page) * size.width + drag)
                            .accessibilityHidden(index != page)
                    }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                move(by: tap.location.x < size.width * 0.35 ? -1 : 1, of: pages.count)
            })
            .simultaneousGesture(DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) || drag != 0 else { return }
                    let outward = (page == 0 && value.translation.width > 0) || (page == pages.count - 1 && value.translation.width < 0)
                    drag = outward ? value.translation.width / 4 : value.translation.width
                }
                .onEnded { value in
                    let far = abs(value.translation.width) > abs(value.translation.height)
                        && abs(value.predictedEndTranslation.width) > size.width * 0.35
                    move(by: !far ? 0 : value.translation.width < 0 ? 1 : -1, of: pages.count)
                })
            .accessibilityScrollAction { edge in
                move(by: edge == .trailing || edge == .bottom ? 1 : -1, of: pages.count)
            }
        }
    }

    private func move(by step: Int, of count: Int) {
        let next = min(max(page + step, 0), max(count - 1, 0))
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.32)) {
            page = next
            drag = 0
        }
    }
}

/// The pages as stops on a line: the ones behind filled, the one on show a ring.
private struct RecapProgress: View {
    let count: Int
    let current: Int
    let ink: Color
    let background: Color

    var body: some View {
        GeometryReader { geometry in
            let step = count > 1 ? geometry.size.width / CGFloat(count - 1) : 0
            let y = geometry.size.height / 2
            if count > 1 {
                Capsule().fill(ink.opacity(0.3)).frame(height: 4).position(x: geometry.size.width / 2, y: y)
                Capsule().fill(ink).frame(width: max(4, step * CGFloat(current)), height: 4)
                    .position(x: step * CGFloat(current) / 2, y: y)
                ForEach(0..<count, id: \.self) { index in
                    let here = index == current
                    Circle()
                        .fill(index < current ? ink : background)
                        .overlay(Circle().strokeBorder(ink.opacity(index <= current ? 1 : 0.45), lineWidth: here ? 4 : 2))
                        .frame(width: here ? 20 : 11, height: here ? 20 : 11)
                        .position(x: step * CGFloat(index), y: y)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page")
        .accessibilityValue("\(current + 1) of \(count)")
        .accessibilityIdentifier("recapProgress")
        .allowsHitTesting(false)
    }
}
