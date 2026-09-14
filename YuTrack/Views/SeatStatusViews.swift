import SwiftUI

// Sichtbar nur, solange die bezahlten Funktionen erzwungen werden: vorher gaebe es nichts zu
// zaehlen, und ein Hinweis auf Pro waere Werbung fuer etwas, das es nicht gibt.
struct SeatStatusFooter: View {
    let seats: RemoteSeatStatus?
    var context: Context = .members

    enum Context {
        case members
        case invite
    }

    @Environment(EntitlementController.self) private var entitlement
    @Environment(\.appTheme) private var theme: AppTheme

    var body: some View {
        if entitlement.isEnforced, let seats {
            Text(text(for: seats))
                .foregroundStyle(seats.isOverCapacity ? theme.expenseColor : .secondary)
        }
    }

    private func text(for seats: RemoteSeatStatus) -> String {
        switch context {
        case .members:
            SeatStatusSummary.text(taken: seats.taken, capacity: seats.capacity, proMembers: seats.proMembers)
        case .invite:
            SeatStatusSummary.inviteText(freeSeats: seats.freeSeats, capacity: seats.capacity)
        }
    }
}

struct SeatReadOnlyBanner: View {
    let seats: RemoteSeatStatus?
    var fallback: String = ""

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "eye")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Nur lesen")
                    .font(.subheadline.weight(.semibold))
                Text(seats.map { SeatStatusSummary.readOnlyText(taken: $0.taken, capacity: $0.capacity) } ?? fallback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
