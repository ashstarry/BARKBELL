// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// The BODY tab's weight tile opens this paper sheet (designed in the swap sheet's language; no mockup): a number in
/// the user's unit typed on the number pad the logger uses, "Save", the 30-day line once there are three days, and
/// the last few entries with swipe-to-delete. Plain record keeping — the coach says nothing about the number.
struct BodyWeightSheet: View {
    struct Entry: Identifiable, Equatable {
        let id: UUID
        /// "Thu, Nov 26".
        let date: String
        /// "76.2".
        let value: String
    }
    /// "kg" or "lb".
    let unit: String
    let entries: [Entry]
    /// Daily values of the last 30 days, oldest first.
    let trace: [Double]
    /// Saves a weight in the user's unit; false when it was not saved.
    var save: (Double) -> Bool = { _ in true }
    var delete: (UUID) -> Void = { _ in }
    @State private var text: String
    @State private var invalid = false
    @State private var height: CGFloat = 0
    @FocusState private var focused: Bool
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 45
    @Environment(\.locale) private var locale

    init(unit: String, entries: [Entry], trace: [Double], text: String = "", save: @escaping (Double) -> Bool = { _ in true },
         delete: @escaping (UUID) -> Void = { _ in }) {
        self.unit = unit; self.entries = entries; self.trace = trace; self.save = save; self.delete = delete
        _text = State(initialValue: text)
    }

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }

    /// The typed number, read the way the logger reads loads (a comma works as the decimal key).
    // DECISION: a body weight is accepted between 20 and 700 in the user's unit — enough to catch a slipped key,
    // never a judgement.
    static func value(_ text: String) -> Double? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: TrainingNumber.decimalKey)
        guard let value = Double(clean), value.isFinite, (20...700).contains(value) else { return nil }
        return value
    }

    var body: some View {
        LoggerPaperSheet(height: $height) {
            BBLiftLabel(Text(verbatim: copy.text("body.weight.label")), glyph: .plus)
            BBSwapTitle(copy.text("body.weight.title")).padding(.top, 6).padding(.bottom, 12)
            HStack(spacing: 10) {
                TextField(copy.text("body.weight.title"), text: $text, prompt: Text(verbatim: "—").foregroundColor(BBColor.ink.opacity(0.35)))
                    .environment(\.locale, TrainingNumber.locale).keyboardType(.decimalPad).focused($focused)
                    .font(BBFont.face(.mono(800), 28, relativeTo: .title2)).multilineTextAlignment(.center)
                    .foregroundStyle(BBColor.ink).tint(BBColor.ink)
                    .frame(height: 56).frame(maxWidth: .infinity)
                    .bbBox(12, fill: .white, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 3))
                    .accessibilityIdentifier("body.weight.input")
                Text(verbatim: copy.text(unit))
                    .font(BBFont.face(.anton, 24, relativeTo: .title2)).foregroundStyle(BBColor.ink)
                    .frame(minWidth: 36)
            }
            if invalid {
                Text(verbatim: copy.text("body.weight.invalid"))
                    .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(Color(bbRGB: 0xB3261E))
                    .padding(.top, 6)
                    .accessibilityIdentifier("body.weight.invalid")
            }
            Button {
                guard let value = Self.value(text) else { invalid = true; return }
                invalid = false
                if save(value) { text = ""; focused = false } else { invalid = true }
            } label: { Text(verbatim: copy.text("body.weight.save")) }
                .buttonStyle(BBActionButtonStyle(arrow: nil))
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                .padding(.top, 12)
                .accessibilityIdentifier("body.weight.save")
            if trace.count >= 3 {
                BBWeightLine(values: trace, ink: BBColor.ink, dot: Color(bbRGB: 0xB3261E), width: 2.5)
                    .frame(height: 54)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .bbBox(8, fill: BBColor.swapSlip, border: BBColor.ink, width: 2)
                    .padding(.top, 16)
                    .accessibilityIdentifier("body.weight.line")
            }
            Text(verbatim: copy.text("body.weight.recent").uppercased(with: locale))
                .font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3).foregroundStyle(BBColor.paperCaption)
                .padding(.top, 16).padding(.bottom, 4)
            if entries.isEmpty {
                Text(verbatim: copy.text("body.weight.none"))
                    .font(BBFont.face(.barlow(700), 16, relativeTo: .body)).foregroundStyle(BBColor.paperCaption)
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("body.weight.none")
            } else {
                // A plain List gives swipe-to-delete (and its accessibility action); it does not scroll on its own.
                List {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        HStack {
                            Text(verbatim: entry.date).font(BBFont.face(.barlow(700), 17, relativeTo: .body))
                            Spacer()
                            Text(verbatim: entry.value + " " + copy.text(unit))
                                .font(BBFont.face(.mono(800), 16, relativeTo: .body))
                        }
                        .foregroundStyle(BBColor.ink)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2))
                        .listRowSeparatorTint(BBColor.ink.opacity(0.25))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("body.weight.entry." + String(index))
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) { delete(entry.id) } label: {
                                Text(verbatim: copy.text("body.weight.delete"))
                            }
                        }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden).scrollDisabled(true)
                .environment(\.defaultMinListRowHeight, rowHeight - 1)
                .frame(height: CGFloat(entries.count) * rowHeight)
            }
        }
        .accessibilityIdentifier("body.weight")
    }
}
