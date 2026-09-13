import SwiftUI
import UIKit

// Eine Kategorie, so wie der Waehler sie braucht -- unabhaengig davon, ob sie zu den eigenen
// Finanzen oder zu einer Gruppe gehoert. Die Kennung ist der Name: er ist es, der an der
// Buchung gespeichert wird.
struct CategoryChoice: Identifiable, Hashable {
    let name: String
    let emoji: String

    var id: String { name }
}

// Die Kategorie einer Buchung waehlen: eine Reihe von Chips zum Wischen, die haeufigsten vorn,
// dazu ein Weg zu allen mit Suche. Ersetzt das Kachelraster, das bei zwei Dutzend Kategorien
// den ganzen Bildschirm einnahm -- der Chip fuer die richtige Kategorie ist meistens der erste
// oder zweite, und wer eine seltene braucht, tippt sie in der Suche an. Kein Aufklappmenue:
// das war unuebersichtlicher als das Raster.
//
// Halten auf einem Chip bearbeitet die Kategorie, das Plus am Ende legt eine an -- dieselben
// Wege wie vorher bei den Kacheln. Das Blatt dafuer baut der Aufrufer (`editor`, `nil` heisst
// "neu"), weil eigene Kategorien und Gruppenkategorien verschiedene Modelle sind; der Waehler
// zeigt es selbst an, damit es auch ueber dem Suchblatt stehen kann.
struct CategoryChipPicker<Editor: View>: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let choices: [CategoryChoice]
    @Binding var selection: String?
    @ViewBuilder let editor: (CategoryChoice?) -> Editor

    @State private var showingAll = false
    @State private var editing: CategoryEditRequest?

    // Eine gewaehlte Kategorie, die es nicht (mehr) gibt, steht trotzdem vorn -- sonst waere die
    // Auswahl unsichtbar.
    private var visibleChoices: [CategoryChoice] {
        guard let selection, !selection.isEmpty, !choices.contains(where: { $0.name == selection }) else { return choices }
        return [CategoryChoice(name: selection, emoji: "💰")] + choices
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        showingAll = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                            .foregroundStyle(theme.primaryAccent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Alle Kategorien")

                    ForEach(visibleChoices) { choice in
                        CategoryChip(choice: choice, isSelected: selection == choice.name) {
                            select(choice.name)
                        } onLongPress: {
                            editing = CategoryEditRequest(choice: choice)
                        }
                        .id(choice.id)
                    }

                    Button {
                        editing = CategoryEditRequest(choice: nil)
                    } label: {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                            .foregroundStyle(theme.primaryAccent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Kategorie hinzufügen")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .onAppear { reveal(selection, proxy: proxy, animated: false) }
            .onChange(of: selection) { _, newValue in reveal(newValue, proxy: proxy, animated: true) }
        }
        .sheet(isPresented: $showingAll) {
            CategoryPickerSheet(choices: choices, selection: selection, onSelect: { selection = $0 }, editor: editor)
        }
        .sheet(item: $editing) { request in
            editor(request.choice)
        }
    }

    private func select(_ name: String) {
        selection = selection == name ? nil : name
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
    }

    private func reveal(_ name: String?, proxy: ScrollViewProxy, animated: Bool) {
        guard let name, !name.isEmpty else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(name, anchor: .center) }
        } else {
            proxy.scrollTo(name, anchor: .center)
        }
    }
}

struct CategoryEditRequest: Identifiable {
    let choice: CategoryChoice?
    var id: String { choice?.name ?? "" }
}

private struct CategoryChip: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let choice: CategoryChoice
    let isSelected: Bool
    let action: () -> Void
    let onLongPress: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(choice.emoji)
                    .font(.subheadline)
                Text(choice.name)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                isSelected ? theme.primaryAccent.opacity(0.16) : Color(uiColor: .secondarySystemGroupedBackground),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .stroke(isSelected ? theme.primaryAccent : Color.clear, lineWidth: 1.5)
            }
            .foregroundStyle(isSelected ? theme.primaryAccent : Color.primary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onLongPressGesture(perform: onLongPress)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// Alle Kategorien mit Suche -- fuer die seltenen, die in der Reihe weit hinten staenden.
private struct CategoryPickerSheet<Editor: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme

    let choices: [CategoryChoice]
    let selection: String?
    let onSelect: (String) -> Void
    @ViewBuilder let editor: (CategoryChoice?) -> Editor

    @State private var query = ""
    @State private var editing: CategoryEditRequest?

    private var filtered: [CategoryChoice] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return choices }
        return choices.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            List {
                if filtered.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ForEach(filtered) { choice in
                        Button {
                            onSelect(choice.name)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Text(choice.emoji)
                                    .font(.title3)
                                    .frame(width: 32)
                                Text(choice.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if selection == choice.name {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(theme.primaryAccent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button {
                                editing = CategoryEditRequest(choice: choice)
                            } label: {
                                Label("Bearbeiten", systemImage: "pencil")
                            }
                            .tint(theme.primaryAccent)
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Kategorie suchen")
            .navigationTitle("Kategorien")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fertig") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        editing = CategoryEditRequest(choice: nil)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Kategorie hinzufügen")
                }
            }
            .sheet(item: $editing) { request in
                editor(request.choice)
            }
        }
    }
}
