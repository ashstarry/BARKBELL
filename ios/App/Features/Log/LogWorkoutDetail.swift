// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import OpenGymCore
import SwiftUI

/// What the workout page does with the user's decisions (TASK-022). `LogScreen` wires them to `TrainingStore`; the
/// gallery fixtures leave them empty.
struct LogDetailActions {
    var close: () -> Void = {}
    /// Write the edited draft ("Done").
    var save: (WorkoutDraft) throws -> Void = { _ in }
    /// Delete the workout (after the one confirmation).
    var delete: () throws -> Void = {}
    /// The live logger's typo check for a corrected set: (movement, set before the edit, typed kg, typed reps).
    var typo: (WorkoutDraft.Move, WorkoutDraft.Row, Double, Int) -> [TypoWarning] = { _, _, _, _ in [] }
}

/// One finished workout, read first (TASK-022): date and start, length, each movement in order with every set
/// (weight × reps, RPE, warm-ups, missed and "by plan" sets, records), cardio blocks, the movements' notes.
/// "Edit" turns the numbers into keys (the logger's number sheet and typo check), adds "+ Add set", a remove key per
/// set, "Remove exercise", the date and start, and "Delete workout" at the bottom. "Done" saves, "Cancel" discards.
/// b34: a superset shows its chain joint and A1 / A2 tags (H1c); a set's logged drops hang under it (H2b) and are
/// corrected, removed or (for drop-set users) added in edit mode.
struct LogWorkoutDetailView: View {
    let original: WorkoutDraft
    /// Who put it into Apple Health (the delete confirmation says when the watch's copy stays there).
    var health: HealthWorkoutOrigin = .none
    /// Weight unit override (fixtures); nil reads the store's.
    var unitOverride: MassUnit? = nil
    var distanceUnit = "km"
    let actions: LogDetailActions

    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    @State private var draft: WorkoutDraft
    @State private var editing: Bool
    @State private var asking: Bool
    @State private var sheet: Sheet?
    @State private var values = LoggerDraft()
    @State private var field: LoggerEditField = .weight
    @State private var cardioValues = CardioValues()
    @State private var warnings: [TypoWarning] = []
    @State private var pending: (kg: Double, reps: Int, rpe: Double?)?
    @State private var problem = false
    /// b34: the drop being corrected (its place in the set's drops) while the `.drop` sheet is up.
    @State private var dropIndex: Int?
    /// b34: the user has done a drop set before (`usedDropSets`): editing offers "Add a drop" on every move.
    @State private var dropsOptedIn = false

    enum Sheet: String, Identifiable {
        case set, typo, cardio, drop
        var id: String { rawValue }
    }

    init(original: WorkoutDraft, editing: Bool = false, asking: Bool = false, health: HealthWorkoutOrigin = .none,
         unitOverride: MassUnit? = nil, distanceUnit: String = "km", actions: LogDetailActions) {
        self.original = original
        self.health = health
        self.unitOverride = unitOverride
        self.distanceUnit = distanceUnit
        self.actions = actions
        _draft = State(initialValue: original)
        _editing = State(initialValue: editing || asking)
        _asking = State(initialValue: asking)
    }

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }
    private var unit: MassUnit { unitOverride ?? store.unit }
    private var language: ExerciseLanguage { copy.spanish ? .spanish : .english }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    titleBlock
                    if editing { dateRow }
                    if draft.isEmpty {
                        Text(verbatim: copy.text("log.workout.empty")).font(BBFont.face(.barlow(700), 15, relativeTo: .body))
                            .foregroundStyle(BBColor.dim).accessibilityIdentifier("log.workout.empty")
                    }
                    let supersets = LogSupersetLayout(draft.moves)
                    ForEach(Array(draft.moves.enumerated()), id: \.element.id) { index, move in
                        moveCard(move, index: index, tag: supersets.tags[index])
                            .overlay(alignment: .topLeading) {
                                if let joint = supersets.joints[index] { supersetJoint(joint, index: index) }
                            }
                    }
                    ForEach(Array(draft.cardio.enumerated()), id: \.element.id) { index, block in
                        cardioCard(block, index: index)
                    }
                    if editing { deleteKey }
                }
                .frame(maxWidth: 650, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(BBColor.background.ignoresSafeArea())
        .foregroundStyle(BBColor.text)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("log.workout.page")
        .task { dropsOptedIn = (try? store.programData().usedDropSets) == true }
        .sheet(item: $sheet) { sheetContent($0) }
        .alert(Text(verbatim: copy.text("log.workout.delete.title")), isPresented: $asking) {
            Button(role: .destructive) {
                do { try actions.delete() } catch { problem = true }
            } label: { Text(verbatim: copy.text("log.workout.delete.confirm")) }
                .accessibilityIdentifier("log.workout.delete.confirm")
            Button(role: .cancel) {} label: { Text(verbatim: copy.text("Cancel")) }
        } message: {
            Text(verbatim: deleteMessage)
        }
        .alert(Text(verbatim: copy.text("log.workout.problem")), isPresented: $problem) {
            Button(role: .cancel) {} label: { Text(verbatim: copy.text("Close")) }
        }
    }

    private var deleteMessage: String {
        var lines = [copy.text("log.workout.delete.body")]
        if health == .watch { lines.append(copy.text("log.workout.delete.watch")) }
        return lines.joined(separator: "\n\n")
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            if editing {
                Button {
                    draft = original
                    editing = false
                } label: {
                    Text(verbatim: copy.text("Cancel"))
                }
                .buttonStyle(BBButtonStyle(ghost: .init(height: 38, fontSize: 15, expands: false))).bbKeySound(.back)
                .fixedSize()
                .accessibilityIdentifier("log.workout.cancel")
            } else {
                Button(action: actions.close) { BBIconButtonFace(.xmark, width: 38, height: 38) }
                    .buttonStyle(BBPressStyle()).bbKeySound(.back)
                    .accessibilityLabel(Text(verbatim: copy.text("Close")))
                    .accessibilityIdentifier("log.workout.close")
            }
            Spacer(minLength: 0)
            Text(verbatim: copy.text("tab.log")).font(BBFont.face(.anton, 20, relativeTo: .title3)).tracking(0.4)
                .textCase(.uppercase).foregroundStyle(BBColor.dim).accessibilityHidden(true)
            Spacer(minLength: 0)
            Button {
                if editing { save() } else { editing = true }
            } label: {
                Text(verbatim: copy.text(editing ? "Done" : "log.workout.edit"))
            }
            .buttonStyle(BBButtonStyle(ghost: .init(height: 38, fontSize: 15, expands: false, lit: editing)))
            .fixedSize()
            .accessibilityIdentifier(editing ? "log.workout.done" : "log.workout.edit")
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
        .overlay(alignment: .bottom) { Color(bbRGB: 0x1E1E26).frame(height: 1.5) }
    }

    private func save() {
        guard draft != original else { editing = false; return }
        do {
            try actions.save(draft)
            editing = false
        } catch {
            problem = true
        }
    }

    // MARK: Title

    private var tag: String {
        let day = draft.startedAt.formatted(.dateTime.locale(locale).weekday(.abbreviated).month(.abbreviated).day())
            .uppercased(with: locale).replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "")
        return day + " · " + draft.startedAt.formatted(.dateTime.locale(locale).hour().minute()).uppercased(with: locale)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: tag).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.56)
                    .foregroundStyle(BBColor.paper).lineLimit(1).fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(BBColor.ink))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(BBColor.line, lineWidth: 1) }
                    .accessibilityIdentifier("log.workout.date")
                if let length = draft.length {
                    Text(verbatim: String(format: copy.text("%lld min"), locale: locale, max(1, Int(length / 60)))
                        .uppercased(with: locale))
                        .font(BBFont.face(.mono(800), 13, relativeTo: .caption)).foregroundStyle(BBColor.dim)
                }
                if draft.isImported {
                    BBSticker(Text(verbatim: copy.text("log.detail.imported")), tint: .white, size: 11, angle: -3)
                }
            }
            Text(verbatim: copy.plan(draft.name)).font(BBFont.face(.anton, 28, relativeTo: .title)).tracking(0.3)
                .textCase(.uppercase).lineLimit(3).minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
        }
        .accessibilityElement(children: .combine)
    }

    private var dateRow: some View {
        HStack(spacing: 10) {
            Text(verbatim: copy.text("log.workout.when")).font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline))
                .tracking(1.96).textCase(.uppercase).foregroundStyle(BBColor.mute)
            Spacer(minLength: 0)
            DatePicker(selection: $draft.startedAt, in: ...draft.latestStart(now: AppClock.now()),
                       displayedComponents: [.date, .hourAndMinute]) {
                Text(verbatim: copy.text("log.workout.when"))
            }
            .labelsHidden().tint(BBColor.lime).colorScheme(.dark)
            .accessibilityIdentifier("log.workout.datePicker")
        }
        .padding(.horizontal, 12).frame(minHeight: 56)
        .bbBox(14, fill: BBColor.card, border: BBColor.line, width: 1.5)
    }

    // MARK: A movement

    private func weight(_ kg: Double) -> String { WorkoutCopy.number(Mass.kilograms(kg).value(in: unit), locale) }

    private func moveCard(_ move: WorkoutDraft.Move, index: Int, tag: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: store.displayName(exerciseID: move.exerciseID, language: language))
                    .font(BBFont.face(.anton, 21, relativeTo: .title3)).tracking(0.21).textCase(.uppercase)
                    .lineLimit(2).minimumScaleFactor(0.75)
                    .accessibilityAddTraits(.isHeader)
                if let tag {
                    // b34 H1c: the paper A1 / A2 tag, its foot on the name's baseline, tilted −3°.
                    LogMiniTag(text: tag)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                        .rotationEffect(.degrees(-3))
                        .accessibilityIdentifier("log.workout.superset.\(index)")
                }
                Spacer(minLength: 0)
            }
            if let kg = move.bodyKg {
                // b29: the day's body weight, once per card; the cells stay as logged (BW, BW+10).
                let day = String(format: copy.text("log.workout.bodyweightDay"), locale: locale,
                                 weight(kg) + " " + unit.rawValue)
                Text(verbatim: (move.countsBodyweight ? day + " · " + copy.text("log.workout.bodyweightCounts") : day)
                    .uppercased(with: locale))
                    .font(BBFont.face(.barlow(800), 12, relativeTo: .caption)).tracking(12 * 0.12)
                    .foregroundStyle(BBColor.mute).lineLimit(2).minimumScaleFactor(0.8)
                    .padding(.top, 6).padding(.bottom, 7)
                    .accessibilityIdentifier("log.workout.bodyweight.\(index)")
            }
            if !move.note.isEmpty {
                BBNote(Text(verbatim: move.note)).fixedSize().padding(.bottom, 2)
            }
            BBSetsColumns {
                ForEach([copy.text("Set"), "", move.timed ? "" : unit.rawValue.uppercased(),
                         copy.text(move.timed ? "Sec" : "Reps"), ""], id: \.self) { Text(verbatim: $0) }
            }
            .font(BBFont.face(.barlow(800), 12, relativeTo: .caption)).tracking(1.68).textCase(.uppercase)
            .foregroundStyle(BBColor.mute).lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityHidden(true)
            ForEach(Array(move.rows.enumerated()), id: \.element.id) { position, row in
                VStack(spacing: 0) {
                    setRow(row, in: move, move: index, position: position)
                    if !move.timed, row.drops.contains(where: \.done) {
                        // b34 H2b: the row stays as it is; its logged drops hang under it (42.5 below its top, as on the mock-up).
                        dropStrip(row, move: index, position: position).padding(.top, 2.5).padding(.bottom, 0.5)
                    }
                }
            }
            if editing { moveLinks(move, index: index) }
        }
        .padding(12)
        .bbBox(16, fill: BBColor.card, border: BBColor.line, width: 1.5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("log.workout.move.\(index)")
    }

    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 40

    private func setRow(_ row: WorkoutDraft.Row, in move: WorkoutDraft.Move, move index: Int, position: Int) -> some View {
        let badge = row.isWarmup ? copy.text("Warm")
            : String(move.rows[...position].filter { !$0.isWarmup }.count)
        let amount = move.timed ? row.hold.map { String($0) } ?? String(row.reps) : String(row.reps)
        let load = move.timed ? "—" : move.bodyweight
            ? BodyweightLift.label(kg: row.kg, assist: row.assist ?? move.assistsByDefault, unit: unit,
                                   word: copy.text("logger.bw")) : weight(row.kg)
        let editable = editing && !(move.timed && draft.isImported)
        return BBSetsColumns(height: rowHeight) {
            BBBadge(Text(verbatim: badge), warm: row.isWarmup)
            Group {
                if row.isPR {
                    BBSoundWord(Text(verbatim: copy.text("NEW PR!")), size: 16, angle: -7)
                } else {
                    Text(verbatim: remark(row)).font(BBFont.face(.mono(600), 12, relativeTo: .footnote))
                        .foregroundStyle(row.isFailed ? BBColor.coral : BBColor.mute).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            Button { open(row, field: .weight) } label: {
                BBCell(Text(verbatim: load), tone: row.isPR ? .lime : .normal)
            }
            .buttonStyle(BBPressStyle()).disabled(!editable || move.timed)
            .accessibilityLabel(Text(verbatim: copy.text("Weight"))).accessibilityValue(Text(verbatim: load))
            .accessibilityIdentifier("log.workout.weight.\(index).\(position)")
            Button { open(row, field: .reps) } label: {
                BBCell(Text(verbatim: amount), small: true)
            }
            .buttonStyle(BBPressStyle()).disabled(!editable)
            .accessibilityLabel(Text(verbatim: copy.text(move.timed ? "Seconds" : "Reps")))
            .accessibilityValue(Text(verbatim: amount))
            .accessibilityIdentifier("log.workout.reps.\(index).\(position)")
            Group {
                if editing {
                    Button { draft.removeRow(row.id) } label: {
                        BBIcon(.minus, stroke: 3).foregroundStyle(BBColor.coral)
                            .frame(width: 42, height: 36)
                            .bbBox(10, fill: .clear, border: Color(bbRGB: 0x3A3B48), width: 2)
                    }
                    .buttonStyle(BBPressStyle())
                    .accessibilityLabel(Text(verbatim: copy.text("log.workout.removeSet")))
                    .accessibilityIdentifier("log.workout.removeSet.\(index).\(position)")
                } else {
                    BBDone(row.isFailed ? .missed : row.completedAt != nil ? .logged : .todo)
                        .accessibilityHidden(true)
                }
            }
        }
        .bbCurrentRow(editing && editable && sheet != nil && sheet != .drop && values.rowID == row.id)
    }

    // MARK: b34 supersets and drops

    /// The chain key on the joint above a superset member's card (the middle of the 14 pt gap, centred 24 pt in
    /// from the card's edge, over its border) and, on the first joint, "SUPERSET · 3 ROUNDS" beside it (−2°).
    private func supersetJoint(_ joint: LogSupersetLayout.Joint, index: Int) -> some View {
        let names = [joint.upper, joint.lower].map {
            draft.moves.indices.contains($0) ? store.displayName(exerciseID: draft.moves[$0].exerciseID, language: language) : ""
        }
        return ZStack(alignment: .topLeading) {
            LogChainKey()
                .offset(x: 8, y: -23.15)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: String(format: copy.text("superset.link.a11y"), locale: locale,
                                                          names[0], names[1])))
                .accessibilityIdentifier("log.workout.chain.\(index)")
            if let rounds = joint.rounds {
                LogMiniTag(text: rounds == 1 ? copy.text("superset.history.one")
                           : String(format: copy.text("superset.history.other"), locale: locale, String(rounds)))
                    .rotationEffect(.degrees(-2))
                    .offset(x: 66, y: -17)
                    .accessibilityIdentifier("log.workout.supersetRounds.\(index)")
            }
        }
        .allowsHitTesting(false)
    }

    private func dropStrip(_ row: WorkoutDraft.Row, move index: Int, position: Int) -> some View {
        let chips = row.drops.enumerated().filter { $0.element.done }.map { i, drop in
            LogDropStrip.Chip(id: i, text: weight(drop.kg) + " × " + String(drop.reps),
                              spoken: String(format: copy.text("logger.drop.a11y"), locale: locale,
                                             String(row.drops[...i].filter(\.done).count), weight(drop.kg) + " " + unit.rawValue,
                                             String(drop.reps)))
        }
        return LogDropStrip(
            chips: chips, label: copy.text("logger.drop.noRest"), editing: editing,
            removeLabel: copy.text("log.workout.removeDrop"), identifier: "log.workout.drops.\(index).\(position)",
            edit: { openDrop(row, index: $0) },
            remove: { if let last = chips.last { draft.removeDrop(row: row.id, index: last.id) } })
    }

    private func openDrop(_ row: WorkoutDraft.Row, index: Int) {
        guard editing, row.drops.indices.contains(index) else { return }
        var next = LoggerDraft()
        next.rowID = row.id
        next.load = TrainingNumber.format(Mass.kilograms(row.drops[index].kg).value(in: unit), grouping: false)
        next.reps = String(row.drops[index].reps)
        values = next
        field = .weight
        dropIndex = index
        sheet = .drop
    }

    /// "Add a drop" in edit mode: only for a user who has done drop sets, or a move that already has one; hangs a
    /// drop about 20 % lighter (openGym `nextDropWeight`) on the move's last logged working set.
    private func addDropTarget(_ move: WorkoutDraft.Move) -> (row: WorkoutDraft.Row, kg: Double)? {
        guard !move.bodyweight, dropsOptedIn || move.rows.contains(where: { $0.drops.contains(where: \.done) }),
              let row = draft.dropRow(of: move.id), row.drops.count < TrainingStore.dropLimit else { return nil }
        let base = row.drops.last(where: \.done)?.kg ?? row.kg
        let kg = store.nextDropKg(base, percent: TrainingStore.defaultDropPercent)
        guard base > 0, kg > 0, kg < base else { return nil }
        return (row, kg)
    }

    /// The second column: RPE, "by plan", missed.
    private func remark(_ row: WorkoutDraft.Row) -> String {
        if row.isFailed { return copy.text("Missed").uppercased(with: locale) }
        if row.isFilledFromPlan { return copy.text("log.workout.byPlan").uppercased(with: locale) }
        if let rpe = row.rpe { return "RPE " + TrainingNumber.format(rpe) }
        return ""
    }

    private func moveLinks(_ move: WorkoutDraft.Move, index: Int) -> some View {
        HStack(spacing: 18) {
            Button { draft.addRow(to: move.id) } label: {
                Text(verbatim: "+ " + copy.text("Add set")).textCase(.uppercase).foregroundStyle(BBColor.lime)
                    .bbHitArea(width: 60, height: 17)
            }
            .buttonStyle(BBPressStyle()).disabled(move.rows.isEmpty)
            .accessibilityIdentifier("log.workout.addSet.\(index)")
            if let target = addDropTarget(move) {
                // b34: quiet and grey, like the logger's "Add a drop?" chip; never shown to someone who never dropped.
                Button { draft.addDrop(to: move.id, kg: target.kg, limit: TrainingStore.dropLimit) } label: {
                    HStack(spacing: 3) {
                        LogLineGlyph(kind: .drop).stroke(style: StrokeStyle(lineWidth: 3 * 14 / 24, lineCap: .round, lineJoin: .round))
                            .frame(width: 14, height: 14)
                        Text(verbatim: copy.text("log.workout.addDrop")).textCase(.uppercase)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(BBColor.dim)
                    .bbHitArea(width: 60, height: 17)
                }
                .buttonStyle(BBPressStyle())
                .accessibilityIdentifier("log.workout.addDrop.\(index)")
                .layoutPriority(-1)
            }
            Spacer(minLength: 0)
            Button { draft.removeMove(move.id) } label: {
                Text(verbatim: copy.text("log.workout.removeExercise")).textCase(.uppercase).foregroundStyle(BBColor.coral)
                    .bbHitArea(width: 60, height: 17)
            }
            .buttonStyle(BBPressStyle())
            .accessibilityIdentifier("log.workout.removeExercise.\(index)")
        }
        .font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(0.84)
        .padding(.top, 4)
    }

    private func open(_ row: WorkoutDraft.Row, field: LoggerEditField) {
        guard editing else { return }
        var next = LoggerDraft()
        next.rowID = row.id
        next.load = TrainingNumber.format(Mass.kilograms(row.kg).value(in: unit), grouping: false)
        next.reps = String(row.hold ?? row.reps)
        next.rpe = row.rpe.map { TrainingNumber.format($0, grouping: false) } ?? ""
        next.assist = row.assist ?? located(row.id)?.0.assistsByDefault ?? false
        values = next
        self.field = field
        sheet = .set
    }

    private func located(_ id: UUID?) -> (WorkoutDraft.Move, WorkoutDraft.Row)? {
        for move in draft.moves { if let row = move.rows.first(where: { $0.id == id }) { return (move, row) } }
        return nil
    }

    private func apply(confirmed: Bool) {
        guard let (move, row) = located(values.rowID) else { sheet = nil; return }
        let numbers = pending ?? values.numbers(unit: unit, locale: locale, bodyweight: move.bodyweight).map { ($0.kg, $0.reps, $0.rpe) }
        guard let (kg, reps, rpe) = numbers else { return }
        if !confirmed, !move.timed, kg != row.kg || reps != row.reps {
            let found = actions.typo(move, original.moves.first { $0.id == move.id }?.rows.first { $0.id == row.id } ?? row,
                                     kg, reps)
            if !found.isEmpty {
                warnings = found
                pending = (kg, reps, rpe)
                sheet = .typo
                return
            }
        }
        draft.setRow(row.id, kg: kg, reps: reps, rpe: rpe, assist: move.bodyweight ? values.assist : nil)
        pending = nil
        sheet = nil
    }

    // MARK: Cardio

    private func cardioName(_ block: WorkoutDraft.Cardio) -> String {
        if let id = block.exerciseID, store.catalogue[id] != nil {
            return store.displayName(exerciseID: id, language: language)
        }
        return copy.text(CardioWorkbenchView.name(block.kind))
    }

    private func cardioFacts(_ block: WorkoutDraft.Cardio) -> [(String, String)] {
        var facts: [(String, String)] = [(copy.text("Time"), WorkoutCopy.clock(TimeInterval(block.durationSeconds)))]
        let miles = distanceUnit == "mi"
        if let meters = block.distanceMeters {
            let value = miles ? meters / 1609.344 : meters / 1000
            facts.append((copy.text("log.workout.distance"), WorkoutCopy.number((value * 100).rounded() / 100, locale) + " " + (miles ? "mi" : "km")))
        }
        if let speed = block.speedKPH {
            let value = miles ? speed / 1.609344 : speed
            facts.append((copy.text("log.workout.speed"), WorkoutCopy.number((value * 10).rounded() / 10, locale) + " " + (miles ? "mph" : "km/h")))
        }
        if let incline = block.inclinePercent {
            facts.append((copy.text("Incline"), WorkoutCopy.number(incline, locale) + " %"))
        }
        if let level = block.resistance { facts.append((copy.text("Level"), String(level))) }
        return facts
    }

    private func cardioCard(_ block: WorkoutDraft.Cardio, index: Int) -> some View {
        Button {
            guard editing else { return }
            cardioValues = CardioValues(block, miles: distanceUnit == "mi")
            sheet = .cardio
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: cardioName(block)).font(BBFont.face(.anton, 21, relativeTo: .title3)).tracking(0.21)
                        .textCase(.uppercase).lineLimit(2).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    BBSticker(Text(verbatim: copy.text("Cardio")), tint: BBColor.rose, size: 11, angle: -2)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8, alignment: .leading)],
                          alignment: .leading, spacing: 8) {
                    ForEach(cardioFacts(block), id: \.0) { label, value in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: label).font(BBFont.face(.barlow(800), 12, relativeTo: .caption)).tracking(1.4)
                                .textCase(.uppercase).foregroundStyle(BBColor.mute)
                            Text(verbatim: value).font(BBFont.face(.mono(800), 17, relativeTo: .body))
                                .foregroundStyle(BBColor.text).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                        .bbBox(10, fill: Color(bbRGB: 0x0D0D11), border: editing ? BBColor.lime.opacity(0.6) : Color(bbRGB: 0x2C2C37),
                               width: 1.5)
                    }
                }
            }
            .padding(12)
            .bbBox(16, fill: BBColor.card, border: BBColor.line, width: 1.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle()).disabled(!editing)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("log.workout.cardio.\(index)")
    }

    // MARK: Delete

    private var deleteKey: some View {
        Button { asking = true } label: {
            Text(verbatim: copy.text("log.workout.delete")).font(BBFont.face(.anton, 17, relativeTo: .headline))
                .tracking(0.5).textCase(.uppercase).foregroundStyle(BBColor.red)
                .frame(maxWidth: .infinity).frame(height: 48)
                .bbBox(12, fill: .clear, border: BBColor.red, width: 2)
        }
        .buttonStyle(BBPressStyle())
        .padding(.top, 14)
        .accessibilityIdentifier("log.workout.delete")
    }

    // MARK: Sheets

    @ViewBuilder private func sheetContent(_ selected: Sheet) -> some View {
        switch selected {
        case .set:
            LoggerNumberSheet(
                draft: $values, selected: field, failed: located(values.rowID)?.1.isFailed == true, unit: unit,
                timed: located(values.rowID)?.0.timed == true, bodyweight: located(values.rowID)?.0.bodyweight == true,
                title: "log.workout.fixSet", action: "log.workout.saveSet",
                cancel: { sheet = nil }
            ) {
                pending = nil
                apply(confirmed: false)
            }
        case .drop:
            LoggerNumberSheet(
                draft: $values, selected: field, failed: false, unit: unit, timed: false,
                title: "log.workout.fixSet", action: "log.workout.saveSet",
                cancel: { sheet = nil; dropIndex = nil }
            ) {
                // A drop is a weight and reps only: the sheet's RPE is not kept.
                guard let id = values.rowID, let index = dropIndex,
                      let numbers = values.numbers(unit: unit, locale: locale) else { return }
                draft.setDrop(row: id, index: index, kg: numbers.kg, reps: numbers.reps)
                dropIndex = nil
                sheet = nil
            }
        case .typo:
            typoPane
        case .cardio:
            CardioEditSheet(values: $cardioValues, miles: distanceUnit == "mi", cancel: { sheet = nil }) {
                guard let numbers = cardioValues.numbers(miles: distanceUnit == "mi") else { return }
                draft.setCardio(cardioValues.id, seconds: numbers.seconds, distanceMeters: numbers.meters,
                                speedKPH: numbers.speed, incline: numbers.incline, resistance: numbers.level)
                sheet = nil
            }
        }
    }

    private var typoPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            LoggerSheetHeader(title: "Check that number", cancel: { pending = nil; sheet = nil })
            ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
                switch warning {
                case .weight(let typed, let reference, _):
                    Text(verbatim: WorkoutCopy.text(
                        "You entered %@ %@. Your previous best was %@ %@.", locale,
                        weight(typed.kilograms), unit.rawValue, weight(reference.kilograms), unit.rawValue))
                case .repetitions(let typed, let reference, _):
                    Text(verbatim: WorkoutCopy.text(
                        "You entered %@ reps. Your previous best was %@.", locale,
                        WorkoutCopy.number(typed, locale), WorkoutCopy.number(reference, locale)))
                }
            }
            .font(BBFont.body)
            BBPrimaryButton(text: Text(verbatim: copy.text("Edit the number"))) { pending = nil; sheet = .set }
                .accessibilityIdentifier("log.workout.typo.edit")
            BBOutlinedButton(text: Text(verbatim: copy.text("log.workout.keepNumber"))) { apply(confirmed: true) }
                .bbKeySound(.big)
                .accessibilityIdentifier("log.workout.typo.keep")
            Spacer(minLength: 0)
        }
        .padding(18)
        .foregroundStyle(BBColor.text).background(BBColor.background)
        .presentationDetents([.medium]).presentationDragIndicator(.visible)
        .accessibilityElement(children: .contain).accessibilityIdentifier("log.workout.typo")
    }
}

/// The cardio block's numbers while they are typed (time in minutes, distance in the user's unit).
struct CardioValues: Equatable {
    var id = UUID()
    var minutes = ""
    var distance = ""
    var speed = ""
    var incline = ""
    var level = ""
    var hasSpeed = false, hasIncline = false, hasLevel = false

    init() {}

    init(_ block: WorkoutDraft.Cardio, miles: Bool) {
        id = block.id
        minutes = TrainingNumber.format((Double(block.durationSeconds) / 6).rounded() / 10, grouping: false)
        distance = block.distanceMeters.map {
            TrainingNumber.format(((miles ? $0 / 1609.344 : $0 / 1000) * 100).rounded() / 100, grouping: false)
        } ?? ""
        speed = block.speedKPH.map { TrainingNumber.format(((miles ? $0 / 1.609344 : $0) * 10).rounded() / 10, grouping: false) } ?? ""
        incline = block.inclinePercent.map { TrainingNumber.format($0, grouping: false) } ?? ""
        level = block.resistance.map(String.init) ?? ""
        hasSpeed = block.speedKPH != nil
        hasIncline = block.inclinePercent != nil
        hasLevel = block.resistance != nil
    }

    /// Parsed values, or nil while one is not a number (an empty distance clears it).
    func numbers(miles: Bool) -> (seconds: Int, meters: Double?, speed: Double?, incline: Double?, level: Int?)? {
        func decimal(_ text: String) -> Double? {
            Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: TrainingNumber.decimalKey))
        }
        guard let minutes = decimal(minutes), minutes.isFinite, minutes > 0 else { return nil }
        var meters: Double?
        if !distance.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let value = decimal(distance), value.isFinite, value >= 0 else { return nil }
            meters = value * (miles ? 1609.344 : 1000)
        }
        var kph: Double?
        if hasSpeed {
            guard let value = decimal(speed), value.isFinite, value >= 0 else { return nil }
            kph = miles ? value * 1.609344 : value
        }
        var grade: Double?
        if hasIncline {
            guard let value = decimal(incline), value.isFinite else { return nil }
            grade = value
        }
        var resistance: Int?
        if hasLevel {
            guard let value = Int(level), value >= 0 else { return nil }
            resistance = value
        }
        return (Int((minutes * 60).rounded()), meters, kph, grade, resistance)
    }
}

/// The cardio block's fields, laid out like the logger's number sheet.
struct CardioEditSheet: View {
    @Binding var values: CardioValues
    let miles: Bool
    let cancel: () -> Void
    let save: () -> Void
    @Environment(\.locale) private var locale
    @FocusState private var focused: Int?

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                LoggerSheetHeader(title: "log.workout.fixCardio", cancel: cancel)
                field(0, copy.text("log.workout.minutes"), $values.minutes, pad: .decimalPad, id: "log.workout.cardio.minutes")
                field(1, copy.text("log.workout.distance") + " (" + (miles ? "mi" : "km") + ")", $values.distance,
                      pad: .decimalPad, id: "log.workout.cardio.distance")
                if values.hasSpeed {
                    field(2, copy.text("log.workout.speed") + " (" + (miles ? "mph" : "km/h") + ")", $values.speed,
                          pad: .decimalPad, id: "log.workout.cardio.speed")
                }
                if values.hasIncline {
                    field(3, copy.text("Incline") + " (%)", $values.incline, pad: .decimalPad, id: "log.workout.cardio.incline")
                }
                if values.hasLevel {
                    field(4, copy.text("Level"), $values.level, pad: .numberPad, id: "log.workout.cardio.level")
                }
                BBPrimaryButton(text: Text(verbatim: copy.text("log.workout.saveSet")), action: save)
                    .disabled(values.numbers(miles: miles) == nil)
                    .accessibilityIdentifier("log.workout.cardio.save")
            }
            .padding(18)
        }
        .foregroundStyle(BBColor.text).background(BBColor.background)
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .task { focused = 0 }
    }

    private func field(_ index: Int, _ label: String, _ text: Binding<String>, pad: UIKeyboardType, id: String) -> some View {
        let on = focused == index
        return HStack(spacing: 10) {
            Text(verbatim: label).font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(1.96)
                .textCase(.uppercase).foregroundStyle(on ? BBColor.lime : BBColor.mute)
            Spacer()
            TextField(label, text: text, prompt: Text(verbatim: "—"))
                .environment(\.locale, TrainingNumber.locale).keyboardType(pad).focused($focused, equals: index)
                .font(BBFont.face(.mono(800), 24, relativeTo: .title2)).multilineTextAlignment(.center)
                .foregroundStyle(on ? BBColor.ink : BBColor.text).tint(on ? BBColor.ink : BBColor.lime)
                .frame(width: 132, height: 52)
                .bbBox(12, fill: on ? .white : Color(bbRGB: 0x0D0D11), border: on ? .white : Color(bbRGB: 0x2C2C37), width: 1.5)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 12).frame(minHeight: 64)
        .bbCurrentRow(on)
    }
}
