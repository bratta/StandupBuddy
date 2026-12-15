import SwiftUI

struct DatePickerButton: View {
    @Binding var selection: Date
    var format: Date.FormatStyle = .dateTime.month(.wide).day().year()

    @State private var showingPicker = false

    var body: some View {
        Button(selection.formatted(format)) {
            showingPicker.toggle()
        }
        .buttonStyle(.bordered)
        .popover(isPresented: $showingPicker) {
            GraphicalDatePicker(date: selection) { newDate, pickedDay in
                selection = newDate
                // Close as soon as a day is clicked; stay open while the
                // user pages between months with the arrows.
                if pickedDay { showingPicker = false }
            }
            .padding()
        }
    }
}

// NSViewRepresentable wrapper so we can set focusRingType = .none, which
// SwiftUI's .focusEffectDisabled() cannot reach on the AppKit layer.
private struct GraphicalDatePicker: NSViewRepresentable {
    var date: Date
    /// Called with the new date, and whether it came from clicking a day
    /// (as opposed to paging months with the arrows).
    var onChange: (Date, Bool) -> Void

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.focusRingType = .none
        picker.isBordered = false
        picker.dateValue = date
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.dateChanged(_:))
        context.coordinator.lastDate = date
        return picker
    }

    func updateNSView(_ picker: NSDatePicker, context: Context) {
        // The coordinator outlives this struct, so hand it the current
        // callback on every update. A callback (or Binding) captured once in
        // makeCoordinator goes stale when the host is rebuilt, as happens for
        // rows inside a List, and the picked date is silently dropped.
        context.coordinator.onChange = onChange
        if picker.dateValue != date {
            picker.dateValue = date
            context.coordinator.lastDate = date
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onChange: onChange)
    }

    @MainActor
    final class Coordinator: NSObject {
        var onChange: (Date, Bool) -> Void
        var lastDate: Date = .now

        init(onChange: @escaping (Date, Bool) -> Void) {
            self.onChange = onChange
        }

        @objc func dateChanged(_ sender: NSDatePicker) {
            let newDate = sender.dateValue
            let pickedDay = !Self.isMonthPaging(from: lastDate, to: newDate)
            lastDate = newDate
            onChange(newDate, pickedDay)
        }

        /// The calendar's arrows move the selection exactly one month and keep
        /// the day of the month (clamped for shorter months). Anything else is
        /// a click on a day.
        private static func isMonthPaging(from old: Date, to new: Date) -> Bool {
            let cal = Calendar.current
            func monthIndex(_ d: Date) -> Int {
                cal.component(.year, from: d) * 12 + cal.component(.month, from: d)
            }
            guard abs(monthIndex(new) - monthIndex(old)) == 1 else { return false }
            let oldDay = cal.component(.day, from: old)
            let newDay = cal.component(.day, from: new)
            let daysInNewMonth = cal.range(of: .day, in: .month, for: new)?.count ?? 31
            return newDay == min(oldDay, daysInNewMonth)
        }
    }
}
