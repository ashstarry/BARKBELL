// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import DesignSystem
import OpenGymCore
import SwiftUI

enum LoggerEditField: String, CaseIterable { case weight, reps, rpe }

struct LoggerDraft {
  var rowID: UUID?
  var load = ""
  var reps = ""
  var rpe = ""
  init() {}
  init(_ row: TrainingSetView, unit: MassUnit, locale: Locale) {
    rowID = row.id
    let n = Mass.kilograms(row.kg).value(in: unit)
    load = TrainingNumber.format(n, grouping: false)
    reps = String(row.reps)
  }
  func numbers(unit: MassUnit, locale: Locale) -> (kg: Double, reps: Int, rpe: Double?)? {
    func decimal(_ value: String) -> Double? {
      Double(
        value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(
          of: ",", with: TrainingNumber.decimalKey))
    }
    guard let load = decimal(load), load.isFinite, load >= 0, let reps = Int(reps), reps >= 0,
      rpe.isEmpty || decimal(rpe).map({ (1...10).contains($0) }) == true
    else { return nil }
    return (Mass(load, unit: unit).kilograms, reps, decimal(rpe))
  }
}

struct LoggerNumberSheet: View {
  @Binding var draft: LoggerDraft
  let selected: LoggerEditField
  let failed: Bool
  let unit: MassUnit
  let timed: Bool
  /// TASK-022: the past-workout editor's own title and key (string keys); nil keeps the logger's.
  var title: String? = nil
  var action: String? = nil
  let cancel: () -> Void
  let save: () -> Void
  @Environment(\.locale) private var locale
  @FocusState private var focused: LoggerEditField?
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        LoggerSheetHeader(title: title ?? (failed ? "Missed a set" : "Log this set"), cancel: cancel)
        if failed {
          Text(
            verbatim: WorkoutCopy.text(
              timed ? "Enter the seconds you held." : "Enter the reps you actually finished.",
              locale)
          ).font(BBFont.body)
        }
        ForEach(LoggerEditField.allCases.filter { !timed || $0 != .weight }, id: \.self) { field in
          let label =
            field == .weight
            ? WorkoutCopy.text("Weight", locale) + " (" + unit.rawValue + ")"
            : WorkoutCopy.text(
              field == .rpe ? "RPE (optional)" : timed ? "Seconds" : "Reps", locale)
          let on = focused == field
          HStack(spacing: 10) {
            // th style: Barlow 800, tracking .14em, #7B7C8A
            Text(verbatim: label).font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(1.96)
              .textCase(.uppercase).foregroundStyle(on ? BBColor.lime : BBColor.mute)
            Spacer()
            // .cell / .cell.act at editing size
            TextField(
              label,
              text: field == .weight ? $draft.load : field == .reps ? $draft.reps : $draft.rpe,
              prompt: Text(verbatim: "—")
            )
            .environment(\.locale, TrainingNumber.locale).keyboardType(field == .reps ? .numberPad : .decimalPad).focused(
              $focused, equals: field
            )
            .font(BBFont.face(.mono(800), 24, relativeTo: .title2)).multilineTextAlignment(.center)
            .foregroundStyle(on ? BBColor.ink : BBColor.text).tint(on ? BBColor.ink : BBColor.lime)
            .frame(width: 132, height: 52)
            .bbBox(12, fill: on ? .white : Color(bbRGB: 0x0D0D11), border: on ? .white : Color(bbRGB: 0x2C2C37), width: 1.5)
            .accessibilityIdentifier(
              field == selected ? "logger.input.value" : "logger.input.\(field.rawValue)")
            Button {
              switch field {
              case .weight: draft.load = ""
              case .reps: draft.reps = ""
              case .rpe: draft.rpe = ""
              }
              focused = field
            } label: {
              BBIconButtonFace(.xmark, width: 36, height: 36)
            }
            .buttonStyle(BBPressStyle())
            .opacity(field == selected ? 1 : 0).disabled(field != selected)
            .accessibilityHidden(field != selected)
            .accessibilityLabel("Clear value")
            .accessibilityIdentifier(field == selected ? "logger.input.clear" : "logger.input.clear.\(field.rawValue)")
          }
          .padding(.horizontal, 12).frame(minHeight: 64)
          .bbCurrentRow(on)
        }
        BBPrimaryButton(LocalizedStringKey(action ?? (failed ? "Mark set missed" : "Log this set")), action: save)
          .disabled(
            draft.numbers(unit: unit, locale: locale) == nil
              || (!failed && (Int(draft.reps) ?? 0) <= 0)
          )
          // TASK-031: logs the set (or the miss): the clink is its sound.
          .bbKeySound(.none)
          .accessibilityIdentifier(failed ? "logger.fail.confirm" : "logger.input.save")
      }.padding(18)
    }
    .foregroundStyle(BBColor.text).background(BBColor.background)
    .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    .task { if !failed { focused = selected } }
  }
}

