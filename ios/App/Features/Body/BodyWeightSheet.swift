// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// The BODY tab's weight tile opens this paper sheet (designed in the swap sheet's language; no mockup): a number in
/// the user's unit typed on the number pad the logger uses, "Save", the 30-day line once there are three days, and
/// the last few entries with swipe-to-delete. Plain record keeping — the coach says nothing about the number.
/// b29 (S1): height and body fat above the entries, in the entries' row style; a value read from Apple Health is
/// tagged APPLE HEALTH, an empty or typed one opens a field on tap (the height is asked once).
struct BodyWeightSheet: View {
    struct Entry: Identifiable, Equatable {
        let id: UUID
        /// "Thu, Nov 26".
        let date: String
        /// "76.2".
        let value: String
        /// Read from Apple Health: listed, not deleted here.
        var fromHealth = false
    }
    /// A height or body-fat row's value ("5 ft 10 in", "18.2 %").
    struct Measure: Equatable {
        let text: String
        let fromHealth: Bool
    }
    /// "kg" or "lb".
    let unit: String
    let entries: [Entry]
    /// Daily values of the last 30 days, oldest first.
    let trace: [Double]
    /// b29: the height and body-fat rows (nil: nothing yet, "—").
    var heightValue: Measure?
    var bodyFat: Measure?
    /// Saves a weight in the user's unit; false when it was not saved.
    var save: (Double) -> Bool = { _ in true }
    var delete: (UUID) -> Void = { _ in }
    /// Saves a typed height (true) or body fat (false); false when the text was not a usable value.
    var saveMeasure: (Bool, String) -> Bool = { _, _ in true }
    @State private var text: String
    @State private var invalid = false
    @State private var height: CGFloat = 0
    /// The row being typed into: true = height, false = body fat, nil = none.
    @State private var measuring: Bool?
    @State private var measureText = ""
    @State private var measureInvalid = false
    @FocusState private var focused: Bool
    @FocusState private var measureFocused: Bool
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 45
    @ScaledMetric(relativeTo: .body) private var measureHeight: CGFloat = 44
    @Environment(\.locale) private var locale

    init(unit: String, entries: [Entry], trace: [Double], height: Measure? = nil, bodyFat: Measure? = nil, text: String = "",
         save: @escaping (Double) -> Bool = { _ in true }, delete: @escaping (UUID) -> Void = { _ in },
         saveMeasure: @escaping (Bool, String) -> Bool = { _, _ in true }) {
        self.unit = unit; self.entries = entries; self.trace = trace; self.save = save; self.delete = delete
        self.heightValue = height; self.bodyFat = bodyFat; self.saveMeasure = saveMeasure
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
            // b29 · height and body fat, the entries' row style.
            Text(verbatim: copy.text("body.measure.title").uppercased(with: locale))
                .font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3).foregroundStyle(BBColor.paperCaption)
                .padding(.top, 16).padding(.bottom, 2)
            measureRow(height: true, value: heightValue)
            measureRow(height: false, value: bodyFat)
            if measureInvalid {
                Text(verbatim: copy.text("body.measure.invalid"))
                    .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(Color(bbRGB: 0xB3261E))
                    .padding(.top, 6)
                    .accessibilityIdentifier("body.measure.invalid")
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
                            // A reading from Apple Health is Health's to delete.
                            if !entry.fromHealth {
                                Button(role: .destructive) { delete(entry.id) } label: {
                                    Text(verbatim: copy.text("body.weight.delete"))
                                }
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

    /// One row: "Height" / "Body fat", the APPLE HEALTH tag when Health gave the value, the value on the right in the
    /// entries' mono type, a 1 pt rule under it (ink 25 %). An empty or typed value opens a field on tap.
    @ViewBuilder private func measureRow(height isHeight: Bool, value: Measure?) -> some View {
        let label = copy.text(isHeight ? "body.measure.height" : "body.measure.fat")
        let typing = measuring == isHeight
        HStack(spacing: 8) {
            Text(verbatim: label).font(BBFont.face(.barlow(700), 17, relativeTo: .body))
            if value?.fromHealth == true {
                Text(verbatim: copy.text("body.measure.health").uppercased(with: locale))
                    .font(BBFont.face(.barlow(800), 11, relativeTo: .caption2)).tracking(1.1)
                    .foregroundStyle(BBColor.paperCaption)
                    .padding(.horizontal, 4).padding(.top, 1)
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(BBColor.paperCaption.opacity(0.55), lineWidth: 1.5) }
                    .fixedSize()
            }
            Spacer(minLength: 0)
            if typing {
                TextField(label, text: $measureText,
                          prompt: Text(verbatim: copy.text(isHeight ? (unit == "lb" ? "body.measure.height.prompt.lb" : "body.measure.height.prompt.kg") : "body.measure.fat.prompt"))
                            .foregroundColor(BBColor.ink.opacity(0.35)))
                    .environment(\.locale, TrainingNumber.locale).keyboardType(.decimalPad).focused($measureFocused)
                    .font(BBFont.face(.mono(800), 16, relativeTo: .body)).multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
                    .accessibilityIdentifier(isHeight ? "body.measure.height.input" : "body.measure.fat.input")
                Button {
                    if saveMeasure(isHeight, measureText) { measuring = nil; measureInvalid = false; measureFocused = false }
                    else { measureInvalid = true }
                } label: {
                    Text(verbatim: copy.text("body.weight.save")).font(BBFont.face(.anton, 14, relativeTo: .subheadline))
                        .padding(.horizontal, 9).frame(height: 28)
                        .bbBox(7, fill: BBColor.lime, border: BBColor.ink, width: 2)
                }
                .buttonStyle(BBPressStyle())
                .accessibilityIdentifier(isHeight ? "body.measure.height.save" : "body.measure.fat.save")
            } else {
                Text(verbatim: value?.text ?? "—").font(BBFont.face(.mono(800), 16, relativeTo: .body))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(BBColor.ink)
        .padding(.horizontal, 2)
        .frame(minHeight: measureHeight)
        .overlay(alignment: .bottom) { BBColor.ink.opacity(0.25).frame(height: 1).padding(.horizontal, 2) }
        .contentShape(Rectangle())
        .onTapGesture {
            // Health's value is Health's: a typed one would never show over it.
            guard value?.fromHealth != true, !typing else { return }
            measureText = ""; measureInvalid = false; measuring = isHeight; measureFocused = true
        }
        .accessibilityElement(children: typing ? .contain : .combine)
        .accessibilityAddTraits(value?.fromHealth == true || typing ? [] : .isButton)
        .accessibilityIdentifier(isHeight ? "body.measure.height" : "body.measure.fat")
    }
}
