// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import OpenGymCore
import SwiftUI

/// TASK-026 item 4: words shared by the ADD sheet, the workout page and the toast.
struct PlanEditWords {
    let copy: TrainingCopy
    let locale: Locale

    /// "Full Body A · Mon, Fri".
    func workout(_ workout: PlanWorkout) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let symbols = calendar.shortWeekdaySymbols  // Sunday first
        let days = workout.weekdays.map { symbols[$0 % 7].replacingOccurrences(of: ".", with: "").capitalized(with: locale) }
        let name = copy.plan(workout.name)
        return days.isEmpty ? name : name + " · " + days.joined(separator: ", ")
    }

    /// "3 × 8", "3 × 30 s", "10 min".
    func prescription(sets: Int, amount: Int, timed: Bool, cardio: Bool) -> String {
        if cardio { return copy.text("plan.add.minutesValue", String(max(1, amount / 60))) }
        return timed ? copy.text("plan.add.timedValue", String(sets), String(amount)) : String(sets) + " × " + String(amount)
    }

    /// Whether a catalogue move is cardio (its time is shown in minutes).
    static func isCardio(_ exerciseID: String, _ store: TrainingStore) -> Bool {
        store.catalogue[exerciseID]?.movement.category == "cardio"
    }
}

/// The ADD sheet (designed in the swap sheet's paper language): the move's name and picture, sets × reps (or time)
/// with − / + keys prefilled with what the plan builder would prescribe, then the plan's workouts. One tap on a
/// workout adds the move to it for every week; a workout that already has it shows a tick and cannot take it twice.
struct PlanAddSheet: View {
    let exerciseID: String
    let name: String
    /// Called after the move went in: the workout and the new slot (for Undo).
    let added: (PlanWorkout, UUID) -> Void
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    @SoundFX private var effects
    @State private var height: CGFloat = 0
    @State private var prescription = PlanPrescription(sets: 3, amount: 8, timed: false)
    @State private var workouts: [PlanWorkout] = []
    @State private var loaded = false
    @State private var failed = false

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }
    private var words: PlanEditWords { PlanEditWords(copy: copy, locale: locale) }

    var body: some View {
        LoggerPaperSheet(height: $height) {
            BBLiftLabel(Text(verbatim: name), glyph: .plus)
            HStack(alignment: .center, spacing: 12) {
                BBSwapTitle(copy.text("plan.add.title"))
                Spacer(minLength: 0)
                LibraryThumb(exercise: exerciseID)
                    .frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(width: 64, height: 64)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(BBColor.ink, lineWidth: 2.5) }
                    .rotationEffect(.degrees(3))
            }
            .padding(.top, 6).padding(.bottom, 12)
            steppers.padding(.bottom, 14)
            Text(verbatim: copy.text("plan.add.pick").uppercased(with: locale))
                .font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3).foregroundStyle(BBColor.paperCaption)
                .padding(.bottom, 7)
            if loaded && workouts.isEmpty {
                Text(verbatim: copy.text("plan.add.none"))
                    .font(BBFont.face(.barlow(700), 16, relativeTo: .body)).foregroundStyle(BBColor.paperCaption)
                    .accessibilityIdentifier("plan.add.none")
            }
            VStack(spacing: 7) {
                ForEach(Array(workouts.enumerated()), id: \.element.id) { index, workout in
                    let has = workout.contains(exerciseID)
                    Button { add(to: workout) } label: {
                        BBSwapRow(Text(verbatim: words.workout(workout)), leading: { EmptyView() }) {
                            if has {
                                HStack(spacing: 4) {
                                    BBIcon(.check, size: 18, stroke: 3.4)
                                    Text(verbatim: copy.text("plan.add.already")).font(BBFont.face(.barlow(800), 13, relativeTo: .caption))
                                        .tracking(1.04).textCase(.uppercase).lineLimit(1).fixedSize()
                                }
                                .foregroundStyle(BBColor.paperCaption)
                            } else {
                                BBIcon(.plus, size: 18, stroke: 3.4).foregroundStyle(BBColor.ink)
                                    .frame(width: 30, height: 30).bbBox(8, fill: BBColor.lime, border: BBColor.ink, width: 2)
                            }
                        }
                        .opacity(has ? 0.6 : 1)
                    }
                    // TASK-031: picking the workout to add to is a choice.
                    .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                    .disabled(has)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(has ? .isSelected : [])
                    .accessibilityIdentifier("plan.add.workout." + String(index))
                    .comicSlam(loaded, delay: Double(index) * 0.05, scale: 1.06, angle: 1.5)
                }
            }
            if failed {
                Text(verbatim: copy.text("plan.refusal.failed"))
                    .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.red)
                    .padding(.top, 8)
            }
        }
        .accessibilityIdentifier("plan.add")
        .onAppear(perform: load)
    }

    private func load() {
        prescription = store.suggestedPrescription(for: exerciseID)
        workouts = (try? store.planWorkouts()) ?? []
        loaded = true
    }

    private func add(to workout: PlanWorkout) {
        do {
            let slot = try store.addMove(exerciseID, prescription: prescription, to: workout.id)
            added(workout, slot)
        } catch {
            failed = true
            workouts = (try? store.planWorkouts()) ?? workouts
        }
    }

    // MARK: Steppers

    private var steppers: some View {
        HStack(spacing: 10) {
            if !prescription.cardio {
                PlanStepper(label: copy.text("plan.add.sets"), value: String(prescription.sets), id: "sets",
                            less: prescription.sets > 1, more: prescription.sets < 10) { step in
                    prescription.sets = min(10, max(1, prescription.sets + step))
                }
            }
            let unit = prescription.cardio ? 60 : prescription.timed ? 5 : 1
            let (low, high) = prescription.cardio ? (60, 5_400) : prescription.timed ? (5, 600) : (1, 50)
            PlanStepper(label: copy.text(prescription.cardio ? "plan.add.minutes" : prescription.timed ? "plan.add.seconds" : "plan.add.reps"),
                        value: String(prescription.cardio ? prescription.amount / 60 : prescription.amount), id: "amount",
                        less: prescription.amount > low, more: prescription.amount < high) { step in
                prescription.amount = min(high, max(low, prescription.amount + step * unit))
            }
        }
    }
}

/// Designed: a − value + stepper on paper (white face, 2 pt ink, radius 10; Anton 26 value; Barlow 800 13 label;
/// 44 pt keys).
struct PlanStepper: View {
    let label: String
    let value: String
    let id: String
    let less: Bool
    let more: Bool
    let change: (Int) -> Void
    @SoundFX private var effects

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: label).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3).textCase(.uppercase)
                .foregroundStyle(BBColor.paperCaption).lineLimit(1)
            HStack(spacing: 0) {
                key(.minus, enabled: less, step: -1).accessibilityIdentifier("plan.add." + id + ".less")
                Text(verbatim: value).font(BBFont.face(.anton, 26, relativeTo: .title2)).foregroundStyle(BBColor.ink)
                    .monospacedDigit().contentTransition(.numericText())
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("plan.add." + id + ".value")
                key(.plus, enabled: more, step: 1).accessibilityIdentifier("plan.add." + id + ".more")
            }
            .frame(height: 48)
            .bbBox(10, fill: .white, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 3))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: label))
    }

    private func key(_ glyph: BBGlyph, enabled: Bool, step: Int) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) { change(step) }
        } label: {
            BBIcon(glyph, size: 18, stroke: 3.4).foregroundStyle(BBColor.ink)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        // TASK-031: a stepper (±1) is a small key felt in the hand.
        .buttonStyle(BBPressStyle()).bbKeySound(.smallFelt)
        .disabled(!enabled).opacity(enabled ? 1 : 0.3)
    }
}

/// The toast after an edit: a lime sticker with what happened and an UNDO key; it slams in and leaves by itself.
struct PlanToast: View {
    let text: String
    let undo: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: text.uppercased(with: locale))
                .font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(1.1)
                .foregroundStyle(BBColor.ink).lineLimit(2).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("plan.toast.text")
            Button(action: undo) {
                Text(verbatim: TrainingCopy(locale: locale).text("plan.undo").uppercased(with: locale))
                    .font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(1.1)
                    .foregroundStyle(BBColor.lime)
                    .padding(.horizontal, 12).frame(height: 34)
                    .bbBox(8, fill: BBColor.ink)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            // DECISION: UNDO takes a step back: the back click.
            .buttonStyle(BBPressStyle()).bbKeySound(.back)
            .accessibilityIdentifier("plan.toast.undo")
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 4)
        .bbBox(0, fill: BBColor.lime, border: BBColor.ink, width: 3, shadow: CGSize(width: 4, height: 4))
        .rotationEffect(.degrees(-1.5))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan.toast")
    }
}

/// The Plan tab's own workout page (TASK-026 item 4; it replaces the shared preview sheet on this tab): the workout's
/// moves in order with a remove key each and drag-to-reorder, every change for every week, each with an UNDO.
/// A workout outside the current rotation (an old routine) is shown read-only.
struct PlanWorkoutSheet: View {
    let routineID: UUID
    /// The routine's name and moves when it is not editable (not in the rotation).
    let fallbackName: String
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @SoundFX private var effects
    @State private var workout: PlanWorkout?
    @State private var toast: (text: String, undo: () -> Void)?
    @State private var toastID = 0
    @State private var failed = false

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }
    private var language: ExerciseLanguage { copy.spanish ? .spanish : .english }
    private var words: PlanEditWords { PlanEditWords(copy: copy, locale: locale) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let workout {
                List {
                    ForEach(workout.moves) { move in
                        row(move).listRowBackground(Color.clear).listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 8))
                    }
                    .onMove(perform: move)
                    if workout.cardioMinutes > 0 {
                        Text(verbatim: copy.text("plan.workout.cardio", String(workout.cardioMinutes)))
                            .font(BBFont.face(.barlow(700), 16, relativeTo: .body)).foregroundStyle(BBColor.rose)
                            .listRowBackground(Color.clear).listRowSeparator(.hidden)
                            .moveDisabled(true)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(.active))
                .accessibilityIdentifier("plan.workout.list")
            } else {
                Text(verbatim: copy.text("plan.workout.readOnly"))
                    .font(BBFont.face(.barlow(700), 16, relativeTo: .body)).foregroundStyle(BBColor.dim)
                    .padding(16)
                Spacer()
            }
        }
        .background(BBColor.background.ignoresSafeArea())
        .foregroundStyle(BBColor.text)
        .overlay(alignment: .bottom) {
            if let toast {
                PlanToast(text: toast.text) { undo(toast.undo) }
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .comicSlam(toastID)
            }
        }
        .presentationDragIndicator(.visible)
        .onAppear(perform: reload)
        .alert(copy.text("plan.refusal.failed"), isPresented: $failed) { Button(copy.text("Close")) {} }
        .accessibilityIdentifier("plan.workout")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: (workout.map(words.workout) ?? copy.plan(fallbackName)).uppercased(with: locale))
                    .font(BBFont.face(.anton, 27, relativeTo: .title)).tracking(0.8).lineLimit(2)
                if workout != nil {
                    Text(verbatim: copy.text("plan.workout.hint"))
                        .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.dim)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                dismiss()
            } label: {
                BBIcon(.xmark, size: 18, stroke: 3).frame(width: 44, height: 44)
            }
            .buttonStyle(BBPressStyle()).bbKeySound(.back)
            .accessibilityLabel(Text(verbatim: copy.text("Close")))
            .accessibilityIdentifier("plan.workout.close")
        }
        .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 10)
    }

    private func row(_ move: PlanWorkoutMove) -> some View {
        let name = store.displayName(exerciseID: move.exerciseID, language: language)
        let cardio = PlanEditWords.isCardio(move.exerciseID, store)
        return HStack(spacing: 10) {
            LibraryThumb(exercise: move.exerciseID)
                .frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 6))
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(BBColor.ink, lineWidth: 2) }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: name).font(BBFont.face(.barlow(700), 17, relativeTo: .body)).lineLimit(2)
                Text(verbatim: words.prescription(sets: move.sets, amount: move.amount, timed: move.timed, cardio: cardio))
                    .font(BBFont.face(.mono(800), 13, relativeTo: .caption)).foregroundStyle(BBColor.dim)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // A List row keeps `.borderless` (a custom style could make the whole row the target), so this key is not
            // a shared key style: it cues the small key's click itself (TASK-031 allow-list).
            Button { effects.cue(.smallKey); remove(move, name: name) } label: {
                BBIcon(.xmark, size: 13, stroke: 3.2).foregroundStyle(BBColor.text)
                    .frame(width: 30, height: 30).background(Circle().fill(BBColor.card))
                    .overlay { Circle().strokeBorder(BBColor.line, lineWidth: 2) }
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(verbatim: copy.text("plan.workout.remove", name)))
            .accessibilityIdentifier("plan.workout.remove." + move.exerciseID)
        }
        .padding(.vertical, 6).padding(.horizontal, 10)
        .bbBox(12, fill: BBColor.card, border: BBColor.line, width: 1.5)
        .accessibilityIdentifier("plan.workout.move." + move.exerciseID)
    }

    // MARK: Edits

    private func reload() {
        workout = (try? store.planWorkouts())?.first { $0.id == routineID }
    }

    private func show(_ text: String, undo: @escaping () -> Void) {
        toastID += 1
        let id = toastID
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { toast = (text, undo) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if toastID == id { withAnimation(.easeOut(duration: 0.2)) { toast = nil } }
        }
    }

    private func undo(_ action: () -> Void) {
        action()
        withAnimation(.easeOut(duration: 0.2)) { toast = nil }
        reload()
    }

    private func remove(_ move: PlanWorkoutMove, name: String) {
        do {
            let snapshot = try store.removeMove(move.id, from: routineID)
            withAnimation(.snappy) { reload() }
            show(copy.text("plan.workout.removed", name)) { do { try store.restoreMove(snapshot) } catch { failed = true } }
        } catch { failed = true }
    }

    private func move(_ from: IndexSet, _ to: Int) {
        guard var order = workout?.moves.map(\.id) else { return }
        order.move(fromOffsets: from, toOffset: to)
        do {
            let before = try store.reorderMoves(in: routineID, to: order)
            // A drag, not a key: felt only (TASK-031 allow-list).
            effects.touch(.choiceTapped)
            reload()
            show(copy.text("plan.workout.reordered")) {
                do { try store.reorderMoves(in: routineID, to: before) } catch { failed = true }
            }
        } catch { failed = true }
    }
}
