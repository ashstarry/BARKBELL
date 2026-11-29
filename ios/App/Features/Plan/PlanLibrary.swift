// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI
import UIKit

/// The PLAN tab's LIBRARY half (TASK-026): found by picking, not typing.
///
/// - On top the whole roster's size as a proud sticker ("215 MOVES"), how many the chips leave, a CLEAR key once a
///   chip is moved, and a magnifier key that opens the search field (no longer the main way in).
/// - A row of muscle-group chips (each with the group's signature move as its picture and its count) and a row of gear
///   chips (MY GYM first, then the gear families with the venue step's pictures). One tap picks; chips in a row OR
///   together, the rows AND; an active chip is lime and tilted.
/// - The list is grouped by muscle group under sticky headers. TASK-028 A5: no index bar; while the page scrolls a
///   small pull tab shows on the paper's right edge (`LibraryRail`); dragging it jumps between groups. The list
///   re-forms with a staggered slam when a chip changes.
/// - The keyboard goes away on a tap outside the field and when the list scrolls.
struct PlanLibraryView<Header: View>: View {
    let header: Header
    let index: LibraryIndex?
    let detail: (String) -> Void
    /// The row's "+" key (TASK-026 item 4); nil hides it.
    var add: ((LibraryMove) -> Void)?
    @State private var filter: LibraryFilter
    @State private var searching: Bool
    @FocusState private var focused: Bool
    /// Bumped when a chip changes: the list is rebuilt and its first rows slam in.
    @State private var generation = 0
    /// When the list last re-formed (system uptime), so rows built later by scrolling do not slam.
    @State private var formed = ProcessInfo.processInfo.systemUptime
    @State private var fieldFrame: CGRect = .zero
    /// TASK-028 A5: where the page is scrolled, for the scrub rail only (the list itself never reads it).
    @State private var scroll = LibraryScroll()
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static var space: String { "plan.library.scroll" }

    /// Fixtures only: the scrub rail shown (or held) at a point of its length.
    private let railPreview: LibraryRail.Preview?

    init(index: LibraryIndex?, filter: LibraryFilter = LibraryFilter(), searching: Bool = false,
         railPreview: LibraryRail.Preview? = nil,
         detail: @escaping (String) -> Void, add: ((LibraryMove) -> Void)? = nil, @ViewBuilder header: () -> Header) {
        self.index = index; self.detail = detail; self.add = add; self.header = header(); self.railPreview = railPreview
        _filter = State(initialValue: filter)
        _searching = State(initialValue: searching || !filter.query.isEmpty)
    }

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }

    var body: some View {
        let sections = index?.sections(filter) ?? []
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    header
                    drawer(sections).padding(.top, 4)
                }
                .frame(maxWidth: 650)
                .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 44)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { page in
                    scroll.offset = -page.minY
                    scroll.content = page.height
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { scroll.viewport = $0 }
            // The pull tab is the page's scroll mark (TASK-028 A5).
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.immediately)
            .coordinateSpace(name: Self.space)
            // A tap anywhere outside the field puts the keyboard away (buttons under the tap still work).
            .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named(Self.space)).onEnded { tap in
                if focused, !fieldFrame.insetBy(dx: -6, dy: -6).contains(tap.location) { focused = false }
            })
            .overlay {
                if sections.count >= 3 {
                    LibraryRail(groups: sections.map { section in
                        LibraryRail.Entry(muscle: section.muscle, title: copy.text(section.muscle.labelKey),
                                          count: TrainingNumber.count(section.moves.count), rows: section.moves.count)
                    }, scroll: scroll, proxy: proxy, preview: railPreview, scrubbed: { focused = false })
                }
            }
        }
        .foregroundStyle(BBColor.text)
        .onChange(of: filter.muscles) { _, _ in reform() }
        .onChange(of: filter.gear) { _, _ in reform() }
        .onChange(of: filter.mineOnly) { _, _ in reform() }
    }

    private func reform() {
        formed = ProcessInfo.processInfo.systemUptime
        generation += 1
    }

    // MARK: Drawer

    private func drawer(_ sections: [LibraryIndex.Section]) -> some View {
        BBLibraryDrawer(title: Text(verbatim: copy.text("LIBRARY")), count: Text(verbatim: ""), tilt: 0) {
            VStack(alignment: .leading, spacing: 8) {
                topRow(sections)
                if searching { searchField }
                muscleRow
                gearRow
                list(sections)
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { scroll.drawer = $0 }
    }

    // MARK: Count sticker, CLEAR, search key

    private func topRow(_ sections: [LibraryIndex.Section]) -> some View {
        let total = index?.total ?? 0
        let shown = sections.reduce(0) { $0 + $1.moves.count }
        return HStack(alignment: .center, spacing: 10) {
            BBSticker(Text(verbatim: copy.text("library.count", TrainingNumber.count(total)).uppercased(with: locale)),
                      size: 17, angle: -3)
                .bbPunchIn()
                .accessibilityIdentifier("plan.library.total")
            if index != nil, shown != total {
                Text(verbatim: copy.text("library.shown", TrainingNumber.count(shown)).uppercased(with: locale))
                    .font(BBFont.face(.mono(800), 13, relativeTo: .caption)).foregroundStyle(BBColor.paperCaption)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("plan.library.shown")
            }
            Spacer(minLength: 0)
            if filter.narrowed {
                Button(action: clear) {
                    HStack(spacing: 5) {
                        BBIcon(.xmark, size: 11, stroke: 3.2)
                        Text(verbatim: copy.text("library.reset")).font(BBFont.face(.barlow(800), 13, relativeTo: .caption))
                            .tracking(13 * 0.08).textCase(.uppercase).lineLimit(1).fixedSize()
                    }
                    .foregroundStyle(BBColor.paper)
                    .padding(.horizontal, 10).frame(height: 32)
                    .bbBox(8, fill: BBColor.ink)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(BBPressStyle())
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .accessibilityIdentifier("plan.library.reset")
            }
            Button(action: toggleSearch) {
                LibraryMagnifier()
                    .frame(width: 20, height: 20)
                    .foregroundStyle(searching ? BBColor.ink : BBColor.lime)
                    .frame(width: 40, height: 40)
                    .bbBox(10, fill: searching ? BBColor.lime : BBColor.ink, border: BBColor.ink, width: 2,
                           shadow: CGSize(width: 2, height: 2), shadowColor: .black)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            // TASK-031: the search key switches the field on or off in place: a choice.
            .buttonStyle(BBPressStyle()).bbKeySound(.choice)
            .accessibilityLabel(Text(verbatim: copy.text(searching ? "library.search.close" : "library.search.open")))
            .accessibilityIdentifier("plan.library.searchKey")
        }
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: filter.narrowed)
    }

    private func clear() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7)) {
            filter = LibraryFilter(query: filter.query)
        }
    }

    private func toggleSearch() {
        if searching {
            focused = false
            filter.query = ""
            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.75)) { searching = false }
        } else {
            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.75)) { searching = true }
            DispatchQueue.main.async { focused = true }
        }
    }

    // MARK: Search field (designed from `BBLibrarySearch`, with focus)

    private var searchField: some View {
        HStack(spacing: 8) {
            LibraryMagnifier().frame(width: 18, height: 18).foregroundStyle(BBColor.ink.opacity(0.7))
            TextField(text: $filter.query, prompt: Text(verbatim: copy.text("library.search")).foregroundColor(Color(bbRGB: 0x8A8371))) {
                Text(verbatim: copy.text("library.search"))
            }
            .font(BBFont.face(.barlow(700), 17, relativeTo: .body))
            .foregroundStyle(BBColor.ink).tint(BBColor.ink)
            .autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
            .focused($focused)
            .onSubmit { focused = false }
            .accessibilityIdentifier("plan.library.search")
            if !filter.query.isEmpty {
                Button { filter.query = "" } label: {
                    BBIcon(.xmark, size: 14, stroke: 3).foregroundStyle(BBColor.ink)
                        .frame(width: 26, height: 26).background(Circle().fill(Color(bbRGB: 0xE4DCC4)))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(BBPressStyle())
                .accessibilityLabel(Text(verbatim: copy.text("library.clear")))
            }
        }
        .padding(.leading, 12).padding(.trailing, filter.query.isEmpty ? 12 : 0)
        .frame(minHeight: 44)
        .bbBox(10, fill: .white, border: BBColor.ink, width: 2, shadow: CGSize(width: 0, height: 3), shadowColor: .black)
        .background {
            GeometryReader { box in
                Color.clear
                    .onAppear { fieldFrame = box.frame(in: .named(Self.space)) }
                    .onChange(of: box.frame(in: .named(Self.space))) { _, frame in fieldFrame = frame }
            }
        }
        .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .top).combined(with: .opacity))
    }

    // MARK: Chips

    /// A sideways row of chips (`BBLane`, TASK-028 A1); when the library opens with a chip of this row already picked,
    /// the row starts there.
    private func chipRow<Content: View>(first active: String?, @ViewBuilder _ content: () -> Content) -> some View {
        let chips = content()
        return BBLane(surface: .paper, start: active.map(AnyHashable.init)) {
            HStack(spacing: 8) { chips }.padding(.vertical, 5)
        }
    }

    private var muscleRow: some View {
        chipRow(first: LibraryMuscle.allCases.first { filter.muscles.contains($0) }.map { "muscle." + $0.rawValue }) {
            ForEach(LibraryMuscle.allCases) { muscle in
                let on = filter.muscles.contains(muscle)
                let count = index?.count(muscle, filter) ?? 0
                Button { toggle(muscle) } label: {
                    LibraryChip(picture: index?.picture(muscle).map { AnyView(LibraryThumb(exercise: $0)) },
                                title: copy.text(muscle.labelKey), count: TrainingNumber.count(count), on: on, empty: count == 0)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("plan.library.muscle." + muscle.rawValue)
                .bbLaneItem("muscle." + muscle.rawValue)
            }
        }
    }

    private var gearRow: some View {
        chipRow(first: LibraryGear.allCases.first { filter.gear.contains($0) }.map { "gear." + $0.rawValue }) {
            let mine = index?.mineCount(filter) ?? 0
            Button { toggleMine() } label: {
                LibraryChip(picture: nil, tick: true, title: copy.text("library.mygym.chip"), count: TrainingNumber.count(mine),
                            on: filter.mineOnly, empty: false)
            }
            .buttonStyle(BBPressStyle()).bbKeySound(.choice)
            .accessibilityAddTraits(filter.mineOnly ? .isSelected : [])
            .accessibilityIdentifier("plan.library.mygym")
            .bbLaneItem("gear.mine")
            ForEach(LibraryGear.allCases) { gear in
                let on = filter.gear.contains(gear)
                let count = index?.count(gear, filter) ?? 0
                Button { toggle(gear) } label: {
                    LibraryChip(picture: gear.artName.map { AnyView(LibraryThumb(asset: $0)) } ?? AnyView(LibraryDots()),
                                title: copy.text(gear.labelKey), count: TrainingNumber.count(count), on: on, empty: count == 0)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("plan.library.gear." + gear.rawValue)
                .bbLaneItem("gear." + gear.rawValue)
            }
        }
    }

    private var chipAnimation: Animation? { reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.6) }

    private func toggle(_ muscle: LibraryMuscle) {
        withAnimation(chipAnimation) {
            if filter.muscles.contains(muscle) { filter.muscles.remove(muscle) } else { filter.muscles.insert(muscle) }
        }
    }

    private func toggle(_ gear: LibraryGear) {
        withAnimation(chipAnimation) {
            if filter.gear.contains(gear) { filter.gear.remove(gear) } else { filter.gear.insert(gear) }
        }
    }

    private func toggleMine() {
        withAnimation(chipAnimation) { filter.mineOnly.toggle() }
    }

    // MARK: List

    private func list(_ sections: [LibraryIndex.Section]) -> some View {
        // The running position of each section's first row, for the stagger.
        var starts: [LibraryMuscle: Int] = [:]
        var running = 0
        for section in sections { starts[section.muscle] = running; running += section.moves.count }
        return LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
            ForEach(sections) { section in
                Section {
                    ForEach(Array(section.moves.enumerated()), id: \.element.id) { offset, move in
                        row(move)
                            .modifier(LibrarySlam(order: (starts[section.muscle] ?? 0) + offset, formed: formed, reduceMotion: reduceMotion))
                    }
                } header: {
                    BBLibraryGroupHead(title: Text(verbatim: copy.text(section.muscle.labelKey)),
                                       count: Text(verbatim: TrainingNumber.count(section.moves.count)))
                        .background(BBColor.paper)
                        .accessibilityIdentifier("plan.library.section." + section.muscle.rawValue)
                }
            }
            if sections.isEmpty, index != nil {
                Text(verbatim: copy.text("library.empty"))
                    .font(BBFont.face(.barlow(700), 16, relativeTo: .body)).foregroundStyle(BBColor.paperCaption)
                    .padding(.vertical, 14)
                    .accessibilityIdentifier("plan.library.empty")
            }
        }
        .id(generation)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { scroll.list = $0 }
    }

    private func row(_ move: LibraryMove) -> some View {
        HStack(spacing: 6) {
            Button {
                detail(move.id)
            } label: {
                BBLibraryRow(picture: AnyView(LibraryThumb(exercise: move.id)),
                             name: Text(verbatim: move.name),
                             detail: move.primaryMuscles.isEmpty ? nil : Text(verbatim: move.primaryMuscles.joined(separator: " · ")))
                    .opacity(move.available ? 1 : 0.42)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BBPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint(move.available ? Text(verbatim: "") : Text(verbatim: copy.text("library.notInGym")))
            .accessibilityIdentifier("plan.library." + move.id)
            if let add {
                Button { add(move) } label: {
                    BBIcon(.plus, size: 16, stroke: 3.4).foregroundStyle(BBColor.ink)
                        .frame(width: 30, height: 30)
                        .bbBox(8, fill: BBColor.lime, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 2), shadowColor: .black)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(BBPressStyle())
                .accessibilityLabel(Text(verbatim: copy.text("library.add", move.name)))
                .accessibilityIdentifier("plan.library.add." + move.id)
            }
        }
    }
}

/// TASK-028 A5: where the library page is scrolled (all in the scroll view's own space). The scroll view writes it on
/// every frame; only `LibraryRail` reads it, so scrolling redraws the rail and never the list.
@Observable final class LibraryScroll {
    /// How far the page is scrolled down.
    var offset: CGFloat = 0
    /// The page's whole height and the visible height.
    var content: CGFloat = 0
    var viewport: CGFloat = 0
    /// The paper drawer and the grouped list, where they sit now.
    var drawer: CGRect = .zero
    var list: CGRect = .zero

    /// 0 at the top, 1 at the bottom.
    var progress: CGFloat { content > viewport ? min(1, max(0, offset / (content - viewport))) : 0 }
}

/// TASK-028 A5: the library's scrub rail. At rest nothing shows. While the page scrolls a small lime pull tab rides the
/// paper's right edge at the scroll's progress and slides away about a second after the scroll stops. Pressing it
/// (or the 44 pt strip around it) grows it; dragging moves it with the finger and jumps the list to the group under
/// the finger, a selection tick on each new group, with the group's full name and count beside the finger, to its
/// left, at its height (kept on screen).
// DECISION: the rail gives every group an equal share of its length (like the old index), so a small group is as easy
// to hit with a thumb as a big one; touching the tab does not jump until the finger leaves the share it landed in.
struct LibraryRail: View {
    struct Entry {
        let muscle: LibraryMuscle
        let title: String
        let count: String
        let rows: Int
    }
    let groups: [Entry]
    let scroll: LibraryScroll
    let proxy: ScrollViewProxy
    /// Fixtures only: show the tab at `at` (0…1) of the rail's length, held by a finger or not.
    struct Preview { let at: CGFloat; let held: Bool }
    var preview: Preview?
    /// The list was jumped (the host puts the keyboard away).
    let scrubbed: () -> Void
    @State private var shown = false
    @State private var drag: Drag?
    @State private var hider = Hider()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A drag in progress; the rail's ends are fixed when it starts (the page moves under the finger).
    struct Drag: Equatable {
        var top: CGFloat
        var bottom: CGFloat
        var y: CGFloat
        /// The share the finger landed in, the group shown, and whether the finger has left its first share.
        var start: Int
        var group: Int
        var moved = false
    }

    private final class Hider { var task: Task<Void, Never>? }

    private static let space = "plan.library.rail"

    /// The rail's ends: inside the paper's part of the visible page, 12 pt from either end.
    private func ends(_ height: CGFloat) -> (CGFloat, CGFloat) {
        let top = max(12, scroll.drawer.minY + 12), bottom = min(height - 12, scroll.drawer.maxY - 12)
        return bottom - top < 120 ? (12, height - 12) : (top, bottom)
    }

    private func share(_ y: CGFloat, _ top: CGFloat, _ bottom: CGFloat) -> Int {
        let f = (y - top) / max(1, bottom - top)
        return min(groups.count - 1, max(0, Int((f * CGFloat(groups.count)).rounded(.down))))
    }

    /// The group at the top of the visible list now (estimated from the list's height, rows being alike).
    private func current() -> Int {
        let list = scroll.list
        guard list.height > 0 else { return 0 }
        let f = min(1, max(0, -list.minY / list.height))
        let weights = groups.map { CGFloat($0.rows) + 0.7 }
        let total = weights.reduce(0, +)
        var run: CGFloat = 0
        for (i, w) in weights.enumerated() {
            run += w
            if f * total < run { return i }
        }
        return groups.count - 1
    }

    var body: some View {
        GeometryReader { box in
            let height = box.size.height
            let grabbing = drag != nil
            let w: CGFloat = grabbing ? 14 : 8, h: CGFloat = grabbing ? 58 : 40
            let (top, bottom) = drag.map { ($0.top, $0.bottom) } ?? ends(height)
            let travel = max(0, bottom - top - h)
            let y = drag.map { min(bottom - h / 2, max(top + h / 2, $0.y)) } ?? top + h / 2 + scroll.progress * travel
            // On the paper's 3 pt edge.
            let x = min(box.size.width - w / 2 - 2, scroll.drawer.maxX - 1.5)
            ZStack(alignment: .topLeading) {
                if shown || grabbing {
                    tab(grabbing).frame(width: w, height: h).position(x: x, y: y)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    Color.clear.frame(width: 44, height: h + 28).contentShape(Rectangle())
                        .position(x: min(x, box.size.width - 22), y: y)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                            .onChanged { changed($0, height: height) }
                            .onEnded { _ in
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { drag = nil }
                                retract()
                            })
                }
                if let drag {
                    let edge = x - w / 2 - 10
                    label(groups[drag.group])
                        .frame(width: max(0, edge), alignment: .trailing)
                        .position(x: max(0, edge) / 2, y: min(height - 34, max(34, drag.y)))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.75), value: grabbing)
        }
        .coordinateSpace(name: Self.space)
        .sensoryFeedback(.selection, trigger: drag?.group)
        .onChange(of: scroll.offset) { _, _ in
            guard preview == nil else { return }
            if !shown { withAnimation(.easeOut(duration: 0.18)) { shown = true } }
            retract()
        }
        .task {
            // Fixtures: jump the list as a finger at that point would, then keep the tab shown (or held).
            guard let preview, !groups.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(500))
            let height = scroll.viewport
            let (top, bottom) = ends(height)
            let y = top + preview.at * (bottom - top)
            let group = share(y, top, bottom)
            proxy.scrollTo(groups[group].muscle, anchor: .top)
            shown = true
            if preview.held { drag = Drag(top: top, bottom: bottom, y: y, start: group, group: group, moved: true) }
        }
        .accessibilityHidden(true)
    }

    private func changed(_ value: DragGesture.Value, height: CGFloat) {
        if drag == nil {
            let (top, bottom) = ends(height)
            drag = Drag(top: top, bottom: bottom, y: value.location.y, start: share(value.startLocation.y, top, bottom),
                        group: current())
            scrubbed()
        }
        guard var now = drag else { return }
        now.y = value.location.y
        let under = share(now.y, now.top, now.bottom)
        if now.moved || under != now.start {
            now.moved = true
            if under != now.group {
                now.group = under
                proxy.scrollTo(groups[under].muscle, anchor: .top)
            }
        }
        drag = now
    }

    /// Slide the tab away a second after the last scroll (not while a finger holds it).
    private func retract() {
        hider.task?.cancel()
        hider.task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.1))
            guard !Task.isCancelled, drag == nil else { return }
            withAnimation(.easeIn(duration: 0.2)) { shown = false }
        }
    }

    private func tab(_ grabbing: Bool) -> some View {
        RoundedRectangle(cornerRadius: grabbing ? 7 : 4)
            .fill(BBColor.lime)
            .overlay { RoundedRectangle(cornerRadius: grabbing ? 7 : 4).strokeBorder(BBColor.ink, lineWidth: 2) }
            .overlay {
                if grabbing {
                    VStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Capsule().fill(BBColor.ink).frame(width: 6, height: 2) } }
                }
            }
            .background { RoundedRectangle(cornerRadius: grabbing ? 7 : 4).fill(Color.black).offset(x: 2, y: 2) }
            .allowsHitTesting(false)
    }

    private func label(_ group: Entry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(verbatim: group.title).font(BBFont.face(.anton, 26, relativeTo: .title2)).tracking(26 * 0.04)
                .textCase(.uppercase).foregroundStyle(BBColor.paper)
            Text(verbatim: group.count).font(BBFont.face(.mono(800), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.lime)
        }
        .lineLimit(1).fixedSize()
        .padding(.horizontal, 12).padding(.vertical, 6)
        .bbBox(10, fill: BBColor.ink, border: BBColor.ink, width: 2, shadow: CGSize(width: 3, height: 3), shadowColor: .black)
    }
}

/// Designed: a library chip on the drawer's paper. Off: white face, 2 pt ink, radius 10, a 2 2 black drop; on: lime
/// face, a 3 3 ink drop, −2°. A 28 pt picture box, the name (Barlow 800 14 capitals) and the count (Mono 800 13).
/// A chip whose count is 0 is faded. 44 pt hit area.
struct LibraryChip: View {
    let picture: AnyView?
    var tick = false
    let title: String
    let count: String
    let on: Bool
    let empty: Bool

    var body: some View {
        HStack(spacing: 7) {
            if tick {
                ZStack {
                    RoundedRectangle(cornerRadius: 5).fill(on ? BBColor.ink : .white)
                    RoundedRectangle(cornerRadius: 5).strokeBorder(BBColor.ink, lineWidth: 2)
                    if on { BBIcon(.check, size: 14, stroke: 3.4).foregroundStyle(BBColor.lime) }
                }
                .frame(width: 22, height: 22)
            } else if let picture {
                picture.frame(width: 26, height: 26).clipShape(RoundedRectangle(cornerRadius: 5))
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(BBColor.ink, lineWidth: 1.5) }
            }
            Text(verbatim: title).font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(14 * 0.06)
                .textCase(.uppercase).lineLimit(1).fixedSize()
            Text(verbatim: count).font(BBFont.face(.mono(800), 13, relativeTo: .caption))
                .foregroundStyle(on ? BBColor.ink : BBColor.paperCaption).lineLimit(1).fixedSize()
                .contentTransition(.numericText())
        }
        .foregroundStyle(BBColor.ink)
        .padding(.leading, tick ? 9 : 6).padding(.trailing, 10)
        .frame(height: 38)
        .bbBox(10, fill: on ? BBColor.lime : .white, border: BBColor.ink, width: 2,
               shadow: on ? CGSize(width: 3, height: 3) : CGSize(width: 2, height: 2), shadowColor: on ? BBColor.ink : .black)
        .rotationEffect(.degrees(on ? -2 : 0))
        .opacity(empty && !on ? 0.45 : 1)
        .frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: count))
    }
}

/// Three ink dots: the picture of the gear chip that has no art (OTHER).
private struct LibraryDots: View {
    var body: some View {
        HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().fill(BBColor.ink).frame(width: 4.5, height: 4.5) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(BBColor.paper)
    }
}

/// A round magnifier, stroked in the foreground colour (the `BBLibrarySearch` glyph).
struct LibraryMagnifier: View {
    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 24
            var p = Path()
            p.addEllipse(in: CGRect(x: 3.5 * s, y: 3.5 * s, width: 13 * s, height: 13 * s))
            p.move(to: CGPoint(x: 15 * s, y: 15 * s)); p.addLine(to: CGPoint(x: 20.5 * s, y: 20.5 * s))
            context.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 2.8 * s, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

/// The re-formed list's slam: the first rows arrive at ×1.12 and 2.5°, then spring home one after another, 45 ms
/// apart (at most 0.3 s of delay). Rows built later by scrolling, or under Reduce Motion, only fade (or nothing).
private struct LibrarySlam: ViewModifier {
    let order: Int
    let reduceMotion: Bool
    @State private var shown: Bool

    init(order: Int, formed: TimeInterval, reduceMotion: Bool) {
        self.order = order; self.reduceMotion = reduceMotion
        let fresh = ProcessInfo.processInfo.systemUptime - formed < 0.45
        _shown = State(initialValue: !(fresh && order < 9))
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 1.12, anchor: .leading)
            .rotationEffect(.degrees(shown || reduceMotion ? 0 : 2.5), anchor: .leading)
            .onAppear {
                guard !shown else { return }
                let delay = Double(min(order, 7)) * 0.045
                withAnimation(reduceMotion ? .easeOut(duration: 0.18).delay(delay)
                              : .spring(response: 0.22, dampingFraction: 0.58).delay(delay)) { shown = true }
            }
    }
}

/// A small picture in the library: an exercise's art (by catalogue id) or any art asset, shrunk off the main thread.
struct LibraryThumb: View {
    let name: String?
    @State private var image: UIImage?

    init(exercise id: String) { name = LibraryThumbnails.assetName(for: id) }
    init(asset: String) { name = asset }

    var body: some View {
        ZStack {
            Color.white
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .task(id: name) { if let name { image = await LibraryThumbnails.shared.thumbnail(asset: name) } }
        .accessibilityHidden(true)
    }
}

/// Small copies of the exercise and gear art for the library (the originals are 1080 × 720 JPEGs or large PNGs:
/// decoding one per row on the main thread would stutter the scroll). Made in the background, kept in a cache.
actor LibraryThumbnails {
    static let shared = LibraryThumbnails()
    private let cache = NSCache<NSString, UIImage>()

    func thumbnail(asset name: String) async -> UIImage? {
        if let hit = cache.object(forKey: name as NSString) { return hit }
        guard let full = UIImage(named: name) else { return nil }
        let side = 38 * 3.0
        let scale = max(side / full.size.width, side / full.size.height)
        let size = CGSize(width: (full.size.width * scale).rounded(), height: (full.size.height * scale).rounded())
        guard let small = await full.byPreparingThumbnail(ofSize: size) else { return nil }
        cache.setObject(small, forKey: name as NSString)
        return small
    }

    private static let slugs: [String: String] = {
        guard let url = Bundle.main.url(forResource: "ExerciseArt", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()
    nonisolated static func assetName(for id: String) -> String? { slugs[id].map { "ex_" + $0 } }
}
