import Foundation
import SwiftUI

/// Converts the actual form fields before both age validation and Bazi calculation.
/// DatePicker values represent wall time in the device zone; they are never decoded
/// in the birth-place zone. Lunar fields remain separate from their Gregorian date.
enum BirthInput {
    static func displayCalendar(timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func gregorianDate(_ draft: UserDraft, displayTimeZone: TimeZone = .current) throws -> DateComponents {
        if draft.calendarKind == .gregorian {
            return displayCalendar(timeZone: displayTimeZone).dateComponents([.year, .month, .day], from: draft.birthDate)
        }
        guard let year = draft.lunarYear, (1...9999).contains(year),
              let month = draft.lunarMonth, (1...12).contains(month),
              let day = draft.lunarDay,
              let lunarMonth = LunarYear.fromYear(lunarYear: year)
                .getMonth(lunarMonth: draft.lunarLeapMonth ? -month : month),
              (1...lunarMonth.dayCount).contains(day) else {
            throw BaziCalculationError.invalidLunarDate
        }
        let solar = Lunar.fromYmdHms(
            lunarYear: year, lunarMonth: draft.lunarLeapMonth ? -month : month,
            lunarDay: day, hour: 12
        ).solar
        return DateComponents(year: solar.year, month: solar.month, day: solar.day)
    }

    static func capture(_ input: UserDraft, displayTimeZone: TimeZone = .current) throws -> UserDraft {
        var draft = input
        let calendar = displayCalendar(timeZone: displayTimeZone)
        var date = try gregorianDate(draft, displayTimeZone: displayTimeZone)
        date.hour = 12
        guard let pickerDate = calendar.date(from: date) else { throw CloudBaseProfileError.invalidBirthData }
        let time = calendar.dateComponents([.hour, .minute], from: draft.birthTime)
        draft.birthDate = pickerDate
        draft.birthYear = date.year
        draft.birthMonth = date.month
        draft.birthDay = date.day
        draft.birthHour = draft.unknownBirthTime ? nil : time.hour
        draft.birthMinute = draft.unknownBirthTime ? nil : time.minute
        draft.birthSecond = draft.unknownBirthTime ? nil : 0
        return draft
    }

    static func isAdult(_ draft: UserDraft, now: Date = .now) -> Bool {
        let calendar = displayCalendar(timeZone: .gmt)
        guard let components = try? gregorianDate(draft),
              let birth = calendar.date(from: components),
              let cutoff = calendar.date(byAdding: .year, value: -18, to: calendar.startOfDay(for: now)) else { return false }
        return birth <= cutoff
    }

    static func initializeLunarDate(_ draft: inout UserDraft) {
        let date = displayCalendar().dateComponents([.year, .month, .day], from: draft.birthDate)
        guard let year = date.year, let month = date.month, let day = date.day else { return }
        let lunar = Solar.fromYmdHms(year: year, month: month, day: day, hour: 12).lunar
        draft.lunarYear = lunar.year
        draft.lunarMonth = abs(lunar.month)
        draft.lunarDay = lunar.day
        draft.lunarLeapMonth = lunar.month < 0
    }

    static func restoreDisplayDates(_ draft: inout UserDraft) {
        let calendar = displayCalendar()
        if let year = draft.birthYear, let month = draft.birthMonth, let day = draft.birthDay,
           let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) {
            draft.birthDate = date
        }
        if let hour = draft.birthHour,
           let time = calendar.date(from: DateComponents(year: 2000, month: 1, day: 15,
                                                        hour: hour, minute: draft.birthMinute ?? 0)) {
            draft.birthTime = time
        }
    }
}

struct BirthDateFields: View {
    @Binding var draft: UserDraft

    var body: some View {
        VStack(spacing: 16) {
            Picker("Calendar", selection: $draft.calendarKind) {
                ForEach(CalendarInputKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            if draft.calendarKind == .gregorian {
                DatePicker("Date of Birth", selection: $draft.birthDate, in: ...Date.now, displayedComponents: .date)
                    .environment(\.calendar, BirthInput.displayCalendar())
            } else {
                Stepper(value: lunarValue(\.lunarYear, fallback: 2000), in: 1...BirthInput.displayCalendar().component(.year, from: .now)) {
                    LabeledContent("Lunar Year", value: String(draft.lunarYear ?? 2000))
                }
                Stepper(value: lunarValue(\.lunarMonth, fallback: 1), in: 1...12) {
                    LabeledContent("Lunar Month", value: String(draft.lunarMonth ?? 1))
                }
                Stepper(value: lunarValue(\.lunarDay, fallback: 1), in: 1...30) {
                    LabeledContent("Lunar Day", value: String(draft.lunarDay ?? 1))
                }
                Toggle("Leap Month", isOn: $draft.lunarLeapMonth)
                if (try? BirthInput.gregorianDate(draft)) == nil {
                    Text("This lunar date or leap month does not exist. Check the year, month and day.")
                        .font(.footnote).foregroundStyle(.red)
                }
            }

            Toggle("I don't know my birth time", isOn: $draft.unknownBirthTime)
            if !draft.unknownBirthTime {
                DatePicker("Time of Birth", selection: $draft.birthTime, displayedComponents: .hourAndMinute)
                DisclosureGroup("Time Calculation Options") {
                    Picker("Day Changes At", selection: $draft.dayRolloverPolicy) {
                        Text("Midnight (00:00)").tag(BaziDayRolloverPolicy.midnight)
                        Text("Late Zi Hour (23:00)").tag(BaziDayRolloverPolicy.lateZi)
                    }
                    Picker("If This Time Occurs Twice", selection: $draft.repeatedTimeResolution) {
                        Text("Ask Me to Choose").tag(RepeatedTimeResolution.requireSelection)
                        Text("First Occurrence").tag(RepeatedTimeResolution.firstOccurrence)
                        Text("Second Occurrence").tag(RepeatedTimeResolution.secondOccurrence)
                    }
                    Text("When clocks move back, a local time can occur twice. Choose the occurrence recorded at birth.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            if draft.calendarKind == .lunar && draft.lunarYear == nil { BirthInput.initializeLunarDate(&draft) }
        }
        .onChange(of: draft.calendarKind) { old, new in
            if new == .lunar {
                BirthInput.initializeLunarDate(&draft)
            } else if old == .lunar {
                var lunar = draft
                lunar.calendarKind = .lunar
                if let converted = try? BirthInput.capture(lunar) { draft.birthDate = converted.birthDate }
            }
        }
    }

    private func lunarValue(_ keyPath: WritableKeyPath<UserDraft, Int?>, fallback: Int) -> Binding<Int> {
        Binding(get: { draft[keyPath: keyPath] ?? fallback }, set: { draft[keyPath: keyPath] = $0 })
    }
}
