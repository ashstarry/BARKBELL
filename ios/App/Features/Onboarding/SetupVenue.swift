// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import DesignSystem

// MARK: - 04B where do you train (b2_setup.html, right phone) + 04B-2 the gear grid (b8_gear_menu.html, left phone)

struct SetupVenue: View {
    @Binding var setup: TrainingSetup
    var next: () -> Void
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State var gridOpen = false
    @State private var enlarged: TrainingGearTile?
    @State private var longPressedID: String?
    /// The machines the MACHINES tag switched off last, to bring back on the next tap (TASK-029).
    @State private var lastMachines: [String]?
    private var copy: TrainingCopy { .init(locale: locale) }
    private var selected: [TrainingGearTile] { TrainingGearTile.all.filter { $0.isSelected(in: setup) } }
    private var scene: String {
        ["gym": "scene_big_gym_sq", "apartment": "scene_apartment_gym_sq", "home": "scene_home_gym_sq"][setup.venue] ?? "scene_big_gym_sq"
    }

    var body: some View {
        ZStack(alignment: .top) {
            OnboardingPage {
                OnboardingStepHeader()
                BBOnboard.Headline(Text(verbatim: copy.text("Where do you train?"))).padding(.top, 3)
                venues.padding(.top, 14)
                sceneCard.padding(.top, 16)
                gearSlip.padding(EdgeInsets(top: 17, leading: 1, bottom: 2, trailing: 1))
                BBOnboard.SectionLabel(Text(verbatim: copy.text("TRAINING DAYS"))) {
                    Text(verbatim: copy.text("%@ a week", String(setup.trainingDays.count)).uppercased(with: locale))
                }
                .padding(EdgeInsets(top: 18, leading: 2, bottom: 9, trailing: 2))
                days
            } footer: {
                // The week that follows has its own sound (`.planBuilt`), so this key does not add one.
                OnboardingAction(title: copy.text("Build my week"), action: next)
                    .disabled(setup.trainingDays.isEmpty)
                    .padding(.horizontal, 2).accessibilityIdentifier("onboarding.venue.next")
            }
            .accessibilityHidden(gridOpen)
            if gridOpen {
                gearPanel.padding(.top, 23)
                    .transition(reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .sheet(item: $enlarged, onDismiss: { longPressedID = nil }) { tile in enlargedSheet(tile) }
    }

    /// The three plain venue keys (TASK-029: no description lines; the picture says what each one has).
    private var venues: some View {
        HStack(spacing: 8) {
            ForEach(["gym", "apartment", "home"], id: \.self) { venue in
                let on = setup.venue == venue
                Button {
                    store.chooseVenue(venue, in: &setup); lastMachines = nil
                } label: {
                    Text(verbatim: venueTitle(venue))
                        .onbType(.anton, 16, tracking: 0.05).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .onbPick(on, radius: 12)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice).zIndex(on ? 1 : 0)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("onboarding.venue." + venue)
            }
        }
    }

    private func venueTitle(_ venue: String) -> String {
        venue == "gym" ? copy.text("BIG GYM") : venue == "apartment" ? copy.text("APARTMENT") : copy.text("HOME")
    }

    /// `.scene`: the square picture in a 361 × 318 frame on a 393 pt phone (3.5 pt ink border, radius 18, lime
    /// 2 pt ring, `0 7 0 #000`, −0.6°), cropped a little top and bottom. TASK-029: the tags on it are the switches,
    /// each on the piece of equipment it names (`VenueTag.spots`).
    private var sceneCard: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .circular)
        return Color.clear
            .aspectRatio(354 / 311, contentMode: .fit)
            .overlay {
                GeometryReader { box in
                    TrainingArt.asset(scene).scaledToFill()
                        .frame(width: box.size.width, height: box.size.height)
                        .position(x: box.size.width / 2, y: box.size.height / 2)
                }
                .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14.5, style: .circular))
            .overlay {
                SceneSpots(spots: VenueTag.spots(setup.venue)) {
                    ForEach(VenueTag.spots(setup.venue), id: \.tag) { spot in
                        sceneTag(spot.tag).rotationEffect(.degrees(spot.tilt))
                    }
                }
                .id(setup.venue)
            }
            .padding(3.5)
            .background {
                ZStack {
                    shape.fill(Color.black).offset(y: 7)
                    RoundedRectangle(cornerRadius: 20, style: .circular).fill(BBColor.lime).padding(-2)
                    shape.fill(BBColor.ink)
                }
            }
            .overlay(shape.strokeBorder(BBColor.ink, lineWidth: 3.5))
            .rotationEffect(.degrees(-0.6))
    }

    private func sceneTag(_ tag: VenueTag) -> some View {
        let on = tag.isOn(in: setup)
        let count = VenueMachines.count(in: setup)
        let title = tag != .machines ? copy.text(tag.titleKey)
            : count > 0 ? copy.text("MACHINES · %@", String(count)) : copy.text("MACHINES · PICK BELOW")
        return Button {
            if tag == .machines { VenueMachines.toggle(in: &setup, last: &lastMachines) } else { tag.toggle(in: &setup) }
        } label: {
            SceneTag(title: title, on: on)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.choice)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("onboarding.tag." + tag.rawValue)
    }

    /// `.paper.menu-slip`: MACHINES · n ON (the same count as the tag) and CHANGE, which opens the machine-by-machine
    /// picture grid.
    private var gearSlip: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 8, bottomTrailingRadius: 5, topTrailingRadius: 10)
        let title = copy.text("MACHINES · %@ ON", String(VenueMachines.count(in: setup)))
        return Button {
            withAnimation(reduced ? nil : .spring(duration: 0.32)) { gridOpen = true }
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: title).onbType(.anton, 20, lineHeight: 1.1).foregroundStyle(BBColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Text(verbatim: copy.text("CHANGE")).onbType(.barlow(800), 13, lineHeight: 1).foregroundStyle(BBColor.ink)
                    BBOnboard.Icon(.chevronDown, size: 18, stroke: 2.4).foregroundStyle(BBColor.paper)
                        .frame(width: 30, height: 30).background(BBColor.ink, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .padding(.horizontal, 12 + 3).padding(.vertical, 9 + 3)
            .background {
                ZStack {
                    shape.fill(Color.black).offset(y: 6)
                    shape.fill(BBOnboard.Ink.slip)
                    shape.strokeBorder(BBColor.ink, lineWidth: 3)
                }
            }
            .rotationEffect(.degrees(0.6))
        }
        // TASK-031: CHANGE opens the picture grid: a small key (the grid's tiles are the choices).
        .buttonStyle(BBPressStyle())
        .accessibilityIdentifier("onboarding.gear")
    }

    private var days: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { day in
                let on = setup.trainingDays.contains(day)
                Button {
                    if on { setup.trainingDays.removeAll { $0 == day } }
                    else { setup.trainingDays.append(day); setup.trainingDays.sort() }
                } label: {
                    BBOnboard.Day(Text(verbatim: weekdayCalendar.veryShortStandaloneWeekdaySymbols[day % 7]), on: on)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                .accessibilityLabel(Text(verbatim: weekdayCalendar.standaloneWeekdaySymbols[day % 7]))
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("onboarding.days." + String(day))
            }
        }
    }

    private var weekdayCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar
    }

    // MARK: gear grid

    /// `.paper.gear-panel`: drops over the page from 23 pt below the status bar. 5 × 6 picture tiles, one row per
    /// family, ALL and the lime DONE · n ON.
    private var gearPanel: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14)
        return GeometryReader { box in
            let chrome: CGFloat = 3 + 9 + 24 + 3   // borders + padding top / bottom
            let head: CGFloat = 8 + 34.65 + 16.1   // h1 33 / 1.05, p 14 / 1.15, bottom padding 8
            let footer: CGFloat = 10 + 48
            let free = box.size.height - chrome - head - footer - 12 * 5 + 6
            let row = min(92, max(86, free / 6))
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    gearHead.padding(.horizontal, 3).padding(.bottom, 8)
                    VStack(spacing: 12) {
                        ForEach(0..<6, id: \.self) { r in
                            HStack(spacing: 6) {
                                ForEach(0..<5, id: \.self) { c in gearTile(TrainingGearTile.all[r * 5 + c], index: c) }
                            }
                            .frame(height: row)
                            .padding(.bottom, r == 1 ? -6 : 0)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 9) {
                        Button {
                            for tile in TrainingGearTile.all where !tile.isSelected(in: setup) { tile.toggle(in: &setup) }
                        } label: {
                            Text(verbatim: copy.text("ALL")).onbType(.barlow(800), 16).foregroundStyle(BBColor.ink)
                                .frame(width: 76, height: 40)
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(BBColor.ink, lineWidth: 2))
                        }
                        .buttonStyle(BBPressStyle()).bbKeySound(.choice).accessibilityLabel(Text(verbatim: copy.text("Select all")))
                        OnboardingAction(title: copy.text("DONE · %@ ON", String(selected.count)), arrow: false, height: 48) {
                            withAnimation(reduced ? nil : .spring(duration: 0.3)) { gridOpen = false }
                        }
                        .accessibilityIdentifier("onboarding.gear.done")
                    }
                    .padding(.top, 10)
                }
                .padding(.horizontal, 6 + 3).padding(.top, 9 + 3).padding(.bottom, 24 + 3)
                .frame(minHeight: box.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background {
            ZStack {
                shape.fill(BBOnboard.Ink.slip)
                shape.strokeBorder(BBColor.ink, lineWidth: 3)
            }
            .padding(.bottom, -3)
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private var gearHead: some View {
        VStack(alignment: .leading, spacing: 4) {   // grid gap 4 between the title row and the line
            HStack(alignment: .center, spacing: 4) {
                Text(verbatim: copy.text("TAP WHAT YOU SEE")).onbType(.anton, 33, lineHeight: 1.05, upper: true)
                    .foregroundStyle(BBColor.ink).lineLimit(2).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                BBOnboard.DoubleStamp(Text(verbatim: venueName))
            }
            Text(verbatim: copy.text("Light up what your gym has.")).onbType(.typewriter, 14, lineHeight: 1.15)
                .foregroundStyle(BBColor.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var venueName: String {
        setup.venue == "apartment" ? copy.text("APARTMENT") : setup.venue == "home" ? copy.text("HOME") : copy.text("BIG GYM")
    }

    private func gearTile(_ tile: TrainingGearTile, index: Int) -> some View {
        let on = tile.isSelected(in: setup)
        let full = copy.spanish ? tile.labelES : tile.labelEN
        return Button {
            if longPressedID == tile.id { longPressedID = nil } else { tile.toggle(in: &setup) }
        } label: {
            BBOnboard.GearTile(Text(verbatim: shortName(tile)), on: on, tilt: index.isMultiple(of: 2) ? -1.5 : 1.2,
                               labelSize: tile.artSlug == "kettlebells" ? 12.5 : 13) {
                if tile.artSlug == "other" {
                    Text(verbatim: "+").onbType(.anton, 46, lineHeight: 1).foregroundStyle(BBColor.ink)
                } else { gearArt(tile) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.choice).zIndex(on ? 1 : 0)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.55).onEnded { _ in longPressedID = tile.id; enlarged = tile })
        .accessibilityLabel(Text(verbatim: full)).accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityAction(named: Text(verbatim: copy.text("Enlarge"))) { enlarged = tile }
        .accessibilityIdentifier("onboarding.gear." + tile.id)
    }

    private func gearArt(_ tile: TrainingGearTile) -> some View {
        TrainingArt.gear(tile.artSlug).scaledToFit()
    }

    private func enlargedSheet(_ tile: TrainingGearTile) -> some View {
        SheetPage(title: "Your equipment") {
            if tile.artSlug == "other" { Text(verbatim: "+").onbType(.anton, 120).frame(maxWidth: .infinity) }
            else { TrainingArt.gear(tile.artSlug).scaledToFit().frame(maxHeight: 240).frame(maxWidth: .infinity).background(BBOnboard.Ink.tile) }
            Text(verbatim: copy.spanish ? tile.labelES : tile.labelEN).onbType(.anton, 30, upper: true)
            OnboardingAction(title: tile.isSelected(in: setup) ? copy.text("Remove from my gym") : copy.text("Add to my gym"), arrow: false) {
                tile.toggle(in: &setup); enlarged = nil
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func shortName(_ tile: TrainingGearTile) -> String {
        switch tile.artSlug {
        case "barbell_rack": copy.text("Barbell rack")
        case "smith": copy.text("Smith")
        case "kettlebells": copy.text("Kettlebells")
        case "cables": copy.text("Cables")
        case "pullup_bar": copy.text("Pull-up bar")
        case "leg_press": copy.text("Leg press")
        case "hack_squat": copy.text("Hack squat")
        case "squat_machine": copy.text("Squat machine")
        case "belt_squat": copy.text("Belt squat")
        case "hip_thrust": copy.text("Hip thrust")
        case "leg_extension": copy.text("Leg extension")
        case "leg_curl": copy.text("Leg curl")
        case "calf_raise": copy.text("Calf raise")
        case "hip_abductor": copy.text("Hip in / out")
        case "glute_kickback": copy.text("Glute kickback")
        case "chest_press": copy.text("Chest press")
        case "pec_deck": copy.text("Pec deck")
        case "shoulder_press": copy.text("Shoulder press")
        case "lateral_raise": copy.text("Lateral raise")
        case "dip_machine": copy.text("Dip machine")
        case "lat_pulldown": copy.text("Lat pulldown")
        case "seated_row": copy.text("Seated row")
        case "tbar_row": copy.text("T-bar row")
        case "biceps_curl": copy.text("Biceps curl")
        case "back_extension": copy.text("Back extension")
        case "bands": copy.text("Bands")
        case "assisted_pullup": copy.text("Assisted pull-up")
        case "ab_machine": copy.text("Ab machine")
        case "sled": copy.text("Sled")
        case "other": copy.text("Other")
        default: copy.spanish ? tile.labelES : tile.labelEN
        }
    }
}

/// A switch on the venue picture (TASK-029): lime with a check when on, dark with a dashed edge and a plus when
/// off (the `.have` look at 30 pt, so seven fit on one picture).
private struct SceneTag: View {
    let title: String
    let on: Bool

    var body: some View {
        HStack(spacing: 4) {
            BBOnboard.Icon(on ? .check : .plus, size: 12, stroke: 3.2)
            Text(verbatim: title).onbType(.barlow(800), 12.5, tracking: 0.05, upper: true).lineLimit(1).fixedSize()
        }
        .foregroundStyle(on ? BBColor.ink : BBOnboard.Ink.steel)
        .padding(.leading, 8 + 2).padding(.trailing, 10 + 2)
        .frame(height: 30)
        .background {
            ZStack {
                if on { Capsule().fill(Color.black).offset(x: 2, y: 3) }
                Capsule().fill(on ? BBColor.lime : BBColor.card.opacity(0.94))
                if on { Capsule().strokeBorder(BBColor.ink, lineWidth: 2.2) }
                else { Capsule().strokeBorder(Color(bbRGB: 0x5A5B6A), style: StrokeStyle(lineWidth: 1.8, dash: [5, 3.5])) }
            }
        }
    }
}

/// Places each tag with its centre on its spot (fractions of the square picture; the frame shows its middle
/// `height / width` and crops the rest evenly top and bottom), then nudges it inside the frame with a 4 pt margin.
private struct SceneSpots: Layout {
    let spots: [VenueTag.Spot]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let side = bounds.width, crop = (bounds.width - bounds.height) / 2, margin: CGFloat = 4
        for (spot, view) in zip(spots, subviews) {
            let size = view.sizeThatFits(.unspecified)
            let x = min(max(spot.x * side, size.width / 2 + margin), side - size.width / 2 - margin)
            let y = min(max(spot.y * side - crop, size.height / 2), bounds.height - size.height / 2)
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .center, proposal: ProposedViewSize(size))
        }
    }
}
