import SwiftUI
import UIKit

struct RecurringReminderEditor: View {
    @Binding var leadTimes: [RecurringTransactionReminderLeadTime]

    private var addableLeadTime: RecurringTransactionReminderLeadTime? {
        ([.oneDay] + RecurringTransactionReminderLeadTime.allCases).first { !leadTimes.contains($0) }
    }

    var body: some View {
        ForEach(Array(leadTimes.enumerated()), id: \.element) { index, leadTime in
            HStack(spacing: 12) {
                Image(systemName: "bell")
                    .foregroundStyle(.secondary)

                Picker("Benachrichtigen", selection: binding(at: index)) {
                    ForEach(options(for: leadTime)) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()

                Spacer(minLength: 0)

                Button {
                    remove(at: index)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Erinnerung entfernen")
            }
        }

        if addableLeadTime != nil {
            Button(action: add) {
                Label("Erinnerung", systemImage: "plus.circle.fill")
            }
            .buttonStyle(.borderless)
        }
    }

    private func options(for leadTime: RecurringTransactionReminderLeadTime) -> [RecurringTransactionReminderLeadTime] {
        RecurringTransactionReminderLeadTime.allCases.filter { $0 == leadTime || !leadTimes.contains($0) }
    }

    private func binding(at index: Int) -> Binding<RecurringTransactionReminderLeadTime> {
        Binding(
            get: { leadTimes.indices.contains(index) ? leadTimes[index] : .oneDay },
            set: { newLeadTime in
                guard leadTimes.indices.contains(index), !leadTimes.contains(newLeadTime) else { return }
                leadTimes[index] = newLeadTime
            }
        )
    }

    private func add() {
        guard let addableLeadTime else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            leadTimes.append(addableLeadTime)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    private func remove(at index: Int) {
        guard leadTimes.indices.contains(index) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            leadTimes.remove(at: index)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }
}
