import SwiftUI

/// Day and week numbering for the continuously scrolling Month, Week and Day views.
public nonisolated enum ScrollIndex {
    /// A Monday, so every seventh day index starts a week.
    private static func reference(_ calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2001, month: 1, day: 1)) ?? Date(timeIntervalSinceReferenceDate: 0)
    }

    public static func day(of date: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: reference(calendar), to: calendar.startOfDay(for: date)).day ?? 0
    }

    public static func date(day: Int, calendar: Calendar) -> Date {
        let reference = reference(calendar)
        return calendar.startOfDay(for: calendar.date(byAdding: .day, value: day, to: reference) ?? reference)
    }

    public static func week(of date: Date, calendar: Calendar) -> Int {
        Int((Double(day(of: date, calendar: calendar)) / 7).rounded(.down))
    }

    public static func weekDates(week: Int, calendar: Calendar) -> [Date] {
        (0..<7).map { date(day: week * 7 + $0, calendar: calendar) }
    }

    /// First of the month shown by a month grid whose top row is `topWeek`: the month owning the
    /// Thursday of the third visible row, or of an earlier row when fewer rows are visible.
    public static func shownMonth(topWeek: Int, visibleRows: Int, calendar: Calendar) -> Date {
        let row = topWeek + max(0, min(2, visibleRows / 2))
        let thursday = date(day: row * 7 + 3, calendar: calendar)
        return calendar.date(from: calendar.dateComponents([.year, .month], from: thursday)) ?? thursday
    }

    // shortcut: fixed 2020–2040 scroll range, widened only to include the shown date.
    public static func dayRange(including day: Int, calendar: Calendar) -> ClosedRange<Int> {
        let first = calendar.date(from: DateComponents(year: 2020, month: 1, day: 1)) ?? Date()
        let last = calendar.date(from: DateComponents(year: 2040, month: 12, day: 31)) ?? Date()
        let lower = min(self.day(of: first, calendar: calendar), day - 31)
        let upper = max(self.day(of: last, calendar: calendar), day + 31)
        return lower...upper
    }

    public static func weekRange(including week: Int, calendar: Calendar) -> ClosedRange<Int> {
        let days = dayRange(including: week * 7, calendar: calendar)
        return Int((Double(days.lowerBound) / 7).rounded(.down))...Int((Double(days.upperBound) / 7).rounded(.down))
    }
}

/// Live position of a horizontal day strip, read only by the views that must follow it frame by frame.
@Observable
final class StripOffset {
    var x: CGFloat?
    var columnWidth: CGFloat?
}

/// A lazy scroll of equally sized items that snaps to them. It jumps to `target` whenever
/// `jumpToken` changes and reports every item reaching the leading edge.
struct SteppedScrollView<Item: View>: View {
    let axis: Axis
    let range: ClosedRange<Int>
    let itemLength: CGFloat
    let target: Int
    let jumpToken: Int
    var offset: StripOffset?
    let onStep: (_ leading: Int, _ byUser: Bool) -> Void
    @ViewBuilder let item: (Int) -> Item

    @State private var position: ScrollPosition
    @State private var leading: Int
    /// Set while a resize waits for the content to take the new item length.
    @State private var isRealigning = false

    private struct Step: Equatable {
        var index: Int
        var length: CGFloat
        var contentLength: CGFloat
    }

    init(
        axis: Axis,
        range: ClosedRange<Int>,
        itemLength: CGFloat,
        target: Int,
        jumpToken: Int,
        offset: StripOffset? = nil,
        onStep: @escaping (_ leading: Int, _ byUser: Bool) -> Void,
        @ViewBuilder item: @escaping (Int) -> Item
    ) {
        self.axis = axis
        self.range = range
        self.itemLength = itemLength
        self.target = target
        self.jumpToken = jumpToken
        self.offset = offset
        self.onStep = onStep
        self.item = item
        // Offsets, not item ids: ids far down a long lazy stack are not resolved before layout.
        let start = CGFloat(target - range.lowerBound) * itemLength
        _position = State(initialValue: axis == .vertical ? ScrollPosition(y: start) : ScrollPosition(x: start))
        _leading = State(initialValue: target)
    }

    private func scroll(to index: Int, length: CGFloat) {
        let value = CGFloat(index - range.lowerBound) * length
        // Set directly: a scroll made from a geometry callback may report no further change that frame,
        // which would leave the headers behind.
        offset?.x = value
        if axis == .vertical {
            position.scrollTo(y: value)
        } else {
            position.scrollTo(x: value)
        }
    }

    var body: some View {
        ScrollView(axis == .vertical ? .vertical : .horizontal) {
            Group {
                if axis == .vertical {
                    LazyVStack(spacing: 0) {
                        ForEach(range, id: \.self) { item($0).frame(height: itemLength) }
                    }
                } else {
                    LazyHStack(spacing: 0) {
                        ForEach(range, id: \.self) { item($0).frame(width: itemLength) }
                    }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition($position)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            axis == .vertical ? geometry.contentOffset.y : geometry.contentOffset.x
        } action: { _, value in
            offset?.x = value
        }
        .onScrollGeometryChange(for: Step.self) { geometry in
            let value = axis == .vertical ? geometry.contentOffset.y : geometry.contentOffset.x
            return Step(
                index: range.lowerBound + Int((value / max(1, itemLength)).rounded()),
                length: itemLength,
                contentLength: axis == .vertical ? geometry.contentSize.height : geometry.contentSize.width
            )
        } action: { old, new in
            // Resizing moves the items under the offset: realign once the content has its new size.
            if isRealigning || old.length != new.length {
                isRealigning = abs(new.contentLength - CGFloat(range.count) * new.length) >= new.length
                if !isRealigning {
                    scroll(to: leading, length: new.length)
                }
                return
            }
            // Only a user's scroll changes the leading item.
            guard position.isPositionedByUser, range.contains(new.index) else { return }
            leading = new.index
            onStep(new.index, true)
        }
        .onAppear {
            offset?.columnWidth = itemLength
        }
        .onChange(of: itemLength) { _, length in
            offset?.columnWidth = length
        }
        .onChange(of: jumpToken) {
            leading = target
            scroll(to: target, length: itemLength)
            onStep(target, false)
        }
    }
}

/// Lays out day headers so they stay above the columns of the day strip while it scrolls.
struct StripFollower<Content: View>: View {
    let offset: StripOffset
    let days: [Int]
    let leading: Int
    let lowerBound: Int
    let fallbackWidth: CGFloat
    @ViewBuilder let content: (Int) -> Content

    var body: some View {
        let width = offset.columnWidth ?? fallbackWidth
        let x = offset.x ?? CGFloat(leading - lowerBound) * width

        ZStack(alignment: .topLeading) {
            ForEach(days, id: \.self) { day in
                content(day)
                    .frame(width: width)
                    .offset(x: CGFloat(day - lowerBound) * width - x)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .clipped()
    }
}
