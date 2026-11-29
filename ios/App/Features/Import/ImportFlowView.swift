// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import ImportKit
import OpenGymCore
import SwiftUI
import UniformTypeIdentifiers

/// "Bring your history": the Strong / Hevy CSV import (IMPORT-001), self-contained so any screen can present it —
/// `ImportFlowView { dismiss }` inside an environment that carries the `TrainingStore`. Designed in the app's language
/// (no mockup):
///
/// 1. **Pick** — one key opens the system file picker for a `.csv`.
/// 2. **Summary** — where it came from, workouts, sets, the date range, how many exercises matched, the unmatched
///    names in a short scrolling list ("kept under their own names"), a one-tap kg / lb switch when the file does not
///    say its unit (it re-reads the file), skipped rows as one quiet line, then "Import".
/// 3. **Done** — the counts and what they mean (history and records only: no cards, no streak), and "Undo this import".
///
/// Errors (not an export, an empty file, an unreadable file) are one friendly sentence with a way to try another file.
struct ImportFlowView: View {
    enum Stage: Equatable {
        case pick
        case summary(HistoryImportPreview)
        case done(Done)
        /// After "Undo this import": how many workouts were taken out.
        case undone(Int)
        /// One sentence, already localized.
        case error(String)
    }
    /// What one import wrote (from `ImportBatchInfo`).
    struct Done: Equatable {
        let batchID: UUID
        let workouts: Int
        let sets: Int
        init(batchID: UUID, workouts: Int, sets: Int) { self.batchID = batchID; self.workouts = workouts; self.sets = sets }
        init(_ batch: ImportBatchInfo) { self.init(batchID: batch.id, workouts: batch.workoutCount, sets: batch.setCount) }
    }
    /// Where the file came from, so a unit switch can read it again.
    enum Source: Equatable {
        case file(URL)
        case data(Data, name: String)
    }

    let close: () -> Void
    @State private var stage: Stage
    @State private var source: Source?
    @State private var unit: MassUnit?
    @State private var picking = false
    @State private var confirmUndo = false
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale

    /// The flow from its first page. `close` dismisses it (the host owns the presentation).
    init(close: @escaping () -> Void) {
        self.close = close
        _stage = State(initialValue: .pick)
    }

    /// A given page (screen fixtures).
    init(stage: Stage, source: Source? = nil, close: @escaping () -> Void = {}) {
        self.close = close
        _stage = State(initialValue: stage)
        _source = State(initialValue: source)
    }

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }
    private var service: HistoryImportService {
        HistoryImportService(container: store.container, catalogue: store.catalogue, lowSleep: store.lowSleep)
    }

    var body: some View {
        VStack(spacing: 0) {
            BBSettingsHead(title: Text(verbatim: copy.text("import.title"))) {
                Button(action: close) { BBCloseKey() }
                    .buttonStyle(BBPressStyle()).bbKeySound(.back)
                    .accessibilityLabel(Text(verbatim: copy.text("Close")))
                    .accessibilityIdentifier("import.close")
            }
            .padding(.top, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { page }
                    .frame(maxWidth: 650, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 40)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(BBColor.text)
        .background(BBColor.background.ignoresSafeArea())
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            switch result {
            case .success(let url): read(.file(url), unit: nil)
            case .failure: stage = .error(copy.text("import.error.unreadable"))
            }
        }
        .confirmationDialog(Text(verbatim: undoTitle), isPresented: $confirmUndo, titleVisibility: .visible) {
            Button(role: .destructive, action: undo) { Text(verbatim: copy.text("import.undo.remove")) }
                .accessibilityIdentifier("import.undo.confirm")
            Button(role: .cancel) {} label: { Text(verbatim: copy.text("Cancel")) }
        } message: {
            Text(verbatim: copy.text("import.undo.message"))
        }
    }

    private var undoTitle: String {
        guard case .done(let batch) = stage else { return "" }
        return copy.text(batch.workouts == 1 ? "import.undo.title.one" : "import.undo.title", TrainingNumber.count(batch.workouts))
    }

    // MARK: Pages

    @ViewBuilder private var page: some View {
        switch stage {
        case .pick: pick
        case .summary(let preview): summary(preview)
        case .done(let batch): done(batch)
        case .undone(let removed): undone(removed)
        case .error(let message): failure(message)
        }
    }

    private func paragraph(_ text: String, size: CGFloat = 18, color: Color = BBColor.text) -> some View {
        Text(verbatim: text).font(BBFont.face(.barlow(700), size, relativeTo: .body)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var pick: some View {
        VStack(alignment: .leading, spacing: 14) {
            BBSticker(Text(verbatim: copy.text("import.sticker")), tint: BBColor.yellow, size: 13, angle: -2)
                .padding(.top, 6)
            paragraph(copy.text("import.lead"))
            ImportSteps(steps: [copy.text("import.step.export"), copy.text("import.step.pick"), copy.text("import.step.check")])
            Button(action: choose) { Text(verbatim: copy.text("import.pick")) }
                .buttonStyle(BBActionButtonStyle(arrow: nil))
                .padding(.top, 6)
                .accessibilityIdentifier("import.pick")
            paragraph(copy.text("import.pick.note"), size: 14, color: BBColor.dim)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import.page.pick")
    }

    private func range(_ summary: ImportSummary) -> String? {
        guard let first = summary.firstWorkout, let last = summary.lastWorkout else { return nil }
        let style = Date.FormatStyle.dateTime.locale(locale).month(.abbreviated).day().year()
        return first.formatted(style) + " – " + last.formatted(style)
    }

    private func summary(_ preview: HistoryImportPreview) -> some View {
        let summary = preview.summary
        let names = summary.matched.count + summary.unmatched.count
        let skippedOrLeft = preview.alreadyImported + preview.overlapsLogged
        return VStack(alignment: .leading, spacing: 12) {
            BBSticker(Text(verbatim: copy.text("import.found", preview.source == .strong ? "Strong" : "Hevy")),
                      tint: BBColor.lime, size: 13, angle: -2)
                .padding(.top, 6)
                .accessibilityIdentifier("import.source")
            HStack(spacing: 9) {
                BBBodyRecord(label: Text(verbatim: copy.text("import.workouts")), value: Text(verbatim: TrainingNumber.count(summary.workouts)),
                             unit: nil)
                    .accessibilityIdentifier("import.count.workouts")
                BBBodyRecord(label: Text(verbatim: copy.text("import.sets")), value: Text(verbatim: TrainingNumber.count(summary.sets)),
                             unit: nil)
                    .accessibilityIdentifier("import.count.sets")
            }
            if let range = range(summary) {
                paragraph(range, size: 17, color: BBColor.steel).accessibilityIdentifier("import.range")
            }
            paragraph(copy.text("import.matched", TrainingNumber.count(summary.matched.count), TrainingNumber.count(names)), size: 17)
                .accessibilityIdentifier("import.matched")
            if !summary.unmatched.isEmpty { unmatched(summary.unmatched) }
            if summary.weightUnitAssumed { unitSwitch(summary.weightUnit) }
            if summary.skipped.count > 0 {
                paragraph(copy.text(summary.skipped.count == 1 ? "import.skipped.one" : "import.skipped",
                                    TrainingNumber.count(summary.skipped.count)), size: 14, color: BBColor.dim)
                    .accessibilityIdentifier("import.skipped")
            }
            if skippedOrLeft > 0 {
                paragraph(copy.text(skippedOrLeft == 1 ? "import.already.one" : "import.already", TrainingNumber.count(skippedOrLeft)),
                          size: 14, color: BBColor.dim)
                    .accessibilityIdentifier("import.already")
            }
            if preview.tooOld > 0 {
                paragraph(copy.text(preview.tooOld == 1 ? "import.tooOld.one" : "import.tooOld", TrainingNumber.count(preview.tooOld)),
                          size: 14, color: BBColor.dim)
                    .accessibilityIdentifier("import.tooOld")
            }
            if preview.newWorkouts > 0 {
                Button { confirm(preview) } label: {
                    Text(verbatim: copy.text(preview.newWorkouts == 1 ? "import.go.one" : "import.go",
                                             TrainingNumber.count(preview.newWorkouts)))
                }
                .buttonStyle(BBActionButtonStyle(arrow: nil))
                .padding(.top, 6)
                .accessibilityIdentifier("import.confirm")
            } else {
                paragraph(copy.text("import.nothingNew"), size: 17, color: BBColor.yellow)
                    .accessibilityIdentifier("import.nothingNew")
            }
            Button(action: choose) { Text(verbatim: copy.text("import.another")) }
                .buttonStyle(BBButtonStyle(ghost: .init(height: 44, fontSize: 15)))
                .accessibilityIdentifier("import.another")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import.page.summary")
    }

    /// The names the catalogue did not know, on a short scrolling slip of paper.
    private func unmatched(_ names: [ImportNameCount]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: copy.text("import.unmatched").uppercased(with: locale))
                .font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3).foregroundStyle(BBColor.paperCaption)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: name.name).font(BBFont.face(.barlow(700), 16, relativeTo: .body))
                            Spacer(minLength: 8)
                            Text(verbatim: name.sets == 1 ? copy.text("import.unmatched.set.one")
                                 : copy.text("import.unmatched.sets", TrainingNumber.count(name.sets)))
                                .font(BBFont.face(.mono(800), 12, relativeTo: .caption)).foregroundStyle(BBColor.paperCaption)
                        }
                        .padding(.vertical, 5)
                        .overlay(alignment: .bottom) { Rectangle().fill(BBColor.ink.opacity(0.2)).frame(height: 1) }
                    }
                }
            }
            .frame(maxHeight: 150)
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(BBColor.ink)
        .padding(12)
        .bbBox(10, fill: BBColor.paper, border: BBColor.ink, width: 2.5, shadow: CGSize(width: 0, height: 4), shadowColor: .black)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import.unmatched")
    }

    private func unitSwitch(_ current: MassUnit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                paragraph(copy.text("import.unit"), size: 17)
                Spacer(minLength: 0)
                BBTwoWaySwitch {
                    Button { reread(.kg) } label: { BBSwitchSide(Text(verbatim: copy.text("kg")), on: current == .kg) }
                        .buttonStyle(BBPressStyle()).bbKeySound(.choice).accessibilityIdentifier("import.unit.kg")
                        .accessibilityAddTraits(current == .kg ? .isSelected : [])
                } right: {
                    Button { reread(.lb) } label: { BBSwitchSide(Text(verbatim: copy.text("lb")), on: current == .lb) }
                        .buttonStyle(BBPressStyle()).bbKeySound(.choice).accessibilityIdentifier("import.unit.lb")
                        .accessibilityAddTraits(current == .lb ? .isSelected : [])
                }
            }
            paragraph(copy.text("import.unit.note"), size: 14, color: BBColor.dim)
        }
        .padding(12)
        .bbBox(12, fill: BBColor.card, border: BBColor.yellow, width: 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import.unit")
    }

    private func done(_ batch: Done) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            BBSticker(Text(verbatim: copy.text("import.done.sticker")), tint: BBColor.lime, size: 14, angle: -3)
                .padding(.top, 6)
            BBParagraph([BBRun(copy.text("import.done.title"), .anton, 34, color: BBColor.text, tracking: 0.02, uppercase: true)],
                        lineHeight: 1.05, relativeTo: .largeTitle)
                .accessibilityAddTraits(.isHeader)
            paragraph(copy.text("import.done.counts", TrainingNumber.count(batch.workouts), TrainingNumber.count(batch.sets)),
                      size: 22, color: BBColor.lime)
                .accessibilityIdentifier("import.done.counts")
            paragraph(copy.text("import.done.meaning"), size: 17, color: BBColor.steel)
            Button(action: close) { Text(verbatim: copy.text("Done")) }
                .buttonStyle(BBActionButtonStyle(arrow: nil))
                .padding(.top, 6)
                .accessibilityIdentifier("import.done")
            Button { confirmUndo = true } label: { Text(verbatim: copy.text("import.undo")) }
                .buttonStyle(BBButtonStyle(ghost: .init(height: 44, fontSize: 15)))
                .accessibilityIdentifier("import.undo")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import.page.done")
    }

    private func undone(_ removed: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            paragraph(copy.text(removed == 1 ? "import.undone.one" : "import.undone", TrainingNumber.count(removed)), size: 20)
                .padding(.top, 10)
                .accessibilityIdentifier("import.undone")
            Button(action: close) { Text(verbatim: copy.text("Done")) }
                .buttonStyle(BBActionButtonStyle(arrow: nil))
                .accessibilityIdentifier("import.done")
        }
    }

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            paragraph(message, size: 20, color: BBColor.yellow)
                .padding(.top, 10)
                .accessibilityIdentifier("import.error")
            Button(action: choose) { Text(verbatim: copy.text("import.another")) }
                .buttonStyle(BBActionButtonStyle(arrow: nil))
                .accessibilityIdentifier("import.another")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import.page.error")
    }

    // MARK: Actions

    private func choose() {
        #if DEBUG
        // UI tests hand the app a small CSV through the environment instead of driving the system file picker.
        if let encoded = ProcessInfo.processInfo.environment["BB_IMPORT_CSV"], let data = Data(base64Encoded: encoded) {
            read(.data(data, name: "test.csv"), unit: nil)
            return
        }
        #endif
        picking = true
    }

    private func reread(_ next: MassUnit) {
        guard let source, case .summary(let preview) = stage, preview.summary.weightUnit != next else { return }
        read(source, unit: next)
    }

    private func read(_ next: Source, unit: MassUnit?) {
        source = next
        self.unit = unit
        do {
            let preview: HistoryImportPreview
            switch next {
            case .file(let url): preview = try service.preview(fileAt: url, assumedUnit: unit)
            case .data(let data, let name): preview = try service.preview(data: data, fileName: name, assumedUnit: unit)
            }
            stage = .summary(preview)
        } catch {
            stage = .error(Self.message(for: error, copy: copy))
        }
    }

    private func confirm(_ preview: HistoryImportPreview) {
        do {
            if let batch = try service.confirm(preview) { stage = .done(Done(batch)) } else { stage = .error(copy.text("import.nothingNew")) }
        } catch {
            stage = .error(copy.text("import.error.save"))
        }
    }

    private func undo() {
        guard case .done(let batch) = stage else { return }
        do { stage = .undone(try service.undo(batch.batchID)) } catch { stage = .error(copy.text("import.error.save")) }
    }

    /// One friendly sentence per failure.
    static func message(for error: Error, copy: TrainingCopy) -> String {
        switch error {
        case ImportError.empty: copy.text("import.error.empty")
        case ImportError.unrecognizedHeader: copy.text("import.error.notExport")
        case ImportError.notText: copy.text("import.error.notExport")
        case HistoryImportServiceError.fileTooLarge: copy.text("import.error.tooLarge")
        default: copy.text("import.error.unreadable")
        }
    }
}

/// The three numbered steps on the pick page (Anton numerals on lime tabs, Barlow 700 16 lines).
private struct ImportSteps: View {
    let steps: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: String(index + 1)).font(BBFont.face(.anton, 16, relativeTo: .headline)).foregroundStyle(BBColor.ink)
                        .frame(width: 26, height: 26).bbBox(6, fill: BBColor.lime, border: BBColor.ink, width: 2)
                        .rotationEffect(.degrees(index.isMultiple(of: 2) ? -3 : 2))
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 7 }
                    Text(verbatim: step).font(BBFont.face(.barlow(700), 16, relativeTo: .body))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bbBox(14, fill: BBColor.card, border: BBColor.line, width: 1.5)
    }
}

/// A small row other screens (Settings) can show: the last import and a way to take it back out. Hidden when there is
/// no import. Reads and writes through `HistoryImportService`.
struct ImportUndoRow: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    @State private var batch: ImportBatchInfo?
    @State private var confirm = false
    @State private var removed: Int?

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }
    private var service: HistoryImportService {
        HistoryImportService(container: store.container, catalogue: store.catalogue, lowSleep: store.lowSleep)
    }

    var body: some View {
        Group {
            if let batch {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: copy.text("import.last", batch.source == .strong ? "Strong" : batch.source == .hevy ? "Hevy" : "CSV",
                                                 batch.importedAt.formatted(.dateTime.locale(locale).month(.abbreviated).day())))
                            .font(BBFont.face(.barlow(800), 15, relativeTo: .subheadline))
                        Text(verbatim: copy.text("import.done.counts", TrainingNumber.count(batch.workoutCount), TrainingNumber.count(batch.setCount)))
                            .font(BBFont.face(.barlow(600), 14, relativeTo: .footnote)).foregroundStyle(BBColor.dim)
                    }
                    Spacer(minLength: 0)
                    Button { confirm = true } label: { Text(verbatim: copy.text("import.undo.short")) }
                        .buttonStyle(BBButtonStyle(ghost: .init(height: 36, fontSize: 14, expands: false)))
                        .accessibilityIdentifier("import.row.undo")
                }
                .padding(12)
                .bbBox(12, fill: BBColor.card, border: BBColor.line, width: 1.5)
                .confirmationDialog(Text(verbatim: copy.text(batch.workoutCount == 1 ? "import.undo.title.one" : "import.undo.title",
                                                             TrainingNumber.count(batch.workoutCount))),
                                    isPresented: $confirm, titleVisibility: .visible) {
                    Button(role: .destructive) {
                        removed = try? service.undo(batch.id)
                        self.batch = try? service.lastBatch()
                    } label: { Text(verbatim: copy.text("import.undo.remove")) }
                    Button(role: .cancel) {} label: { Text(verbatim: copy.text("Cancel")) }
                } message: { Text(verbatim: copy.text("import.undo.message")) }
            } else if let removed {
                Text(verbatim: copy.text(removed == 1 ? "import.undone.one" : "import.undone", TrainingNumber.count(removed)))
                    .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.dim)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import.row")
        .task { batch = try? service.lastBatch() }
        .onReceive(NotificationCenter.default.publisher(for: .historyImportChanged)) { _ in batch = try? service.lastBatch() }
    }
}
