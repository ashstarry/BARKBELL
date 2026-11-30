// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// b26 C: "When do I call?" — the paper the reminder time key raises (the starter guide's "I call you" panel and
/// Settings › Reminders). The swap paper's language (`LoggerPaperSheet`): ink lift label with the bell, the Anton title,
/// the balloon-lettered line, four one-tap slots in the tier keys' build (picked = the yellow tilted key), the "Exact
/// time" row with the system's compact time picker, and the small footer. A slot sets the time and closes the paper;
/// the exact picker sets it as it turns (the paper stays until it is closed).
struct ReminderTimeSheet: View {
    /// The minute of the day the nudges come now (picked, or the estimate).
    let minute: Int
    let pick: (Int) -> Void
    let close: () -> Void
    @Environment(\.locale) private var locale
    @State private var height: CGFloat = 0
    @State private var exact: Date = .now
    private var copy: TrainingCopy { .init(locale: locale) }

    var body: some View {
        LoggerPaperSheet(height: $height) {
            BBLiftLabel(Text(verbatim: copy.text("guide.call.tag")), glyph: .bell)
            BBSwapTitle(copy.text("reminder.sheet.title")).padding(.top, 6).padding(.bottom, 4)
            Text(verbatim: copy.text("reminder.sheet.line"))
                .font(BBFont.face(.barlow(800, italic: true), 17, relativeTo: .body)).tracking(0.17).textCase(.uppercase)
                .foregroundStyle(BBColor.ink).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 14)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(ReminderChoice.slots, id: \.minute) { slot in
                    Button {
                        pick(slot.minute)
                        close()
                    } label: {
                        ReminderSlotKey(label: copy.text(slot.key), time: RemindersPanel.clock(slot.minute, locale: locale),
                                        on: slot.minute == minute)
                    }
                    .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                    .accessibilityAddTraits(slot.minute == minute ? .isSelected : [])
                    .accessibilityIdentifier("reminder.slot." + String(slot.minute))
                }
            }
            HStack(spacing: 8) {
                Text(verbatim: copy.text("reminder.sheet.exact"))
                    .font(BBFont.face(.barlow(700), 20, relativeTo: .title3)).foregroundStyle(BBColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                DatePicker(selection: $exact, displayedComponents: .hourAndMinute) {
                    Text(verbatim: copy.text("reminder.sheet.exact"))
                }
                .labelsHidden().datePickerStyle(.compact)
                .accessibilityIdentifier("reminder.exact")
            }
            .padding(.leading, 12 + 2).padding(.trailing, 8 + 2).padding(.vertical, 6 + 2)
            .frame(maxWidth: .infinity, minHeight: 49)
            .bbBox(6, fill: BBColor.swapSlip, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 3))
            .padding(.top, 16)
            BBParagraph([BBRun(copy.text("reminder.sheet.fine"), .barlow(600), 15, color: BBColor.paperCaption)],
                        lineHeight: 1.15, relativeTo: .subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
        }
        // The paper is light: the system's compact picker draws its light face on it.
        .environment(\.colorScheme, .light)
        .onAppear { exact = Self.date(minute) }
        .onChange(of: exact) { _, date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            let picked = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            if picked != minute { pick(picked) }
        }
        .accessibilityIdentifier("reminder.sheet")
    }

    static func date(_ minute: Int) -> Date {
        Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now) ?? .now
    }
}

/// One slot: the tier key's build (radius 11, 2.5 pt ink, `#FFFAF0`, 62 tall, padding 8 12) with the slot's name (Barlow
/// 800 13, .1em, capitals, `#5A5445`) over its time (Anton 24 / 1.2, .02em); picked: yellow, 0 4 black drop, −2°, up 2,
/// the name in ink with a 14 pt check.
struct ReminderSlotKey: View {
    let label: String
    let time: String
    let on: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .circular)
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(verbatim: label.uppercased()).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if on { BBIcon(.check, size: 14, stroke: 3.4) }
            }
            .foregroundStyle(on ? BBColor.ink : BBColor.paperCaption)
            Text(verbatim: time).font(BBFont.face(.anton, 24, relativeTo: .title3)).tracking(24 * 0.02)
                .foregroundStyle(BBColor.ink).lineLimit(1).minimumScaleFactor(0.7)
                // Width-only shrink: a height proposal would shrink the Anton line (36 pt) to the CSS 28.8 box.
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: 28.8)
        }
        // CSS: a 62 pt box whose content (15.6 + 1 + 28.8) runs 4 pt past its padding; it is not clipped.
        .padding(.horizontal, 12 + 2.5).padding(.top, 8 + 2.5)
        .frame(maxWidth: .infinity, minHeight: 62, maxHeight: 62, alignment: .topLeading)
        .background {
            ZStack {
                if on { shape.fill(Color.black).offset(y: 4) }
                shape.fill(on ? BBColor.yellow : BBSettingsInk.tierPaper)
                shape.strokeBorder(BBColor.ink, lineWidth: 2.5)
            }
        }
        .rotationEffect(.degrees(on ? -2 : 0))
        .offset(y: on ? -2 : 0)
        .contentShape(Rectangle())
    }
}

/// The reminder time as a key: ink, radius 10, 2 pt `#4A4B58` edge, 3 3 black drop, the time in lime Anton and the
/// pencil after it (the starter guide's "I call you" panel: 50 tall, Anton 25; Settings › Reminders: smaller).
struct ReminderTimeKey: View {
    let time: String
    var size: CGFloat = 25
    var height: CGFloat = 50
    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: time).font(BBFont.face(.anton, size, relativeTo: .title2))
                .lineLimit(1).minimumScaleFactor(0.6)
            BBIcon(.pencil, size: 18, stroke: 2.4)
        }
        .foregroundStyle(BBColor.lime)
        .padding(.horizontal, 8 + 2)
        .frame(maxWidth: .infinity).frame(height: height)
        .bbBox(10, fill: BBColor.ink, border: BBColor.ghostLine, width: 2, shadow: CGSize(width: 3, height: 3), shadowColor: .black)
        .contentShape(Rectangle())
    }
}
