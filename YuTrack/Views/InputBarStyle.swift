import SwiftUI
import UIKit

// Die Eingabeleiste unten sieht im Kalorienteil und im Einkauf gleich aus -- und soll es auch
// bleiben. Alle Masse stehen deshalb hier und nicht zweimal nebeneinander; wer die Leiste
// anfasst, aendert sie an einer Stelle fuer beide.
nonisolated enum InputBarStyle {
    static let barSpacing: CGFloat = 12
    static let fieldContentSpacing: CGFloat = 8
    static let fieldHeight: CGFloat = 24
    static let fieldHorizontalPadding: CGFloat = 12
    static let fieldVerticalPadding: CGFloat = 10
    // Die halbe Hoehe eines einzeiligen Feldes: damit ist es rund wie eine Kapsel und bleibt auch
    // dann stimmig, wenn der Einkauf seine Mengenzeile aufklappt.
    static let fieldCornerRadius: CGFloat = 22
    static let buttonSize: CGFloat = 44
    static let buttonSymbolSize: CGFloat = 20
    // Abstand der Leiste nach oben und unten. Er gehoert hierher, weil er den sichtbaren Abstand
    // zur Tab-Leiste bestimmt -- im Einkauf war er unten kleiner, und die Leiste sass tiefer.
    static let barVerticalPadding: CGFloat = 12

    @MainActor
    static var textFieldFont: UIFont { .preferredFont(forTextStyle: .body) }
}

private struct InputFieldSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, InputBarStyle.fieldHorizontalPadding)
            .padding(.vertical, InputBarStyle.fieldVerticalPadding)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: InputBarStyle.fieldCornerRadius, style: .continuous)
            )
            .shadow(color: .black.opacity(0.05), radius: 5, y: 2)
    }
}

// Der Rahmen der Leiste: Flaeche bis in den Sicherheitsbereich, Trennlinie nach oben, gleiche
// Abstaende. Auch das gehoert an eine Stelle, sonst sitzt dieselbe Leiste je Bereich anders.
private struct InputBarContainer: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal)
            .padding(.vertical, InputBarStyle.barVerticalPadding)
            .background {
                Color(uiColor: .systemGroupedBackground)
                    .ignoresSafeArea()
                    .overlay(alignment: .top) { Divider() }
            }
    }
}

extension View {
    func inputFieldSurface() -> some View {
        modifier(InputFieldSurface())
    }

    func inputBarContainer() -> some View {
        modifier(InputBarContainer())
    }
}

// Der runde Knopf neben dem Feld: Farbverlauf und ein farbiger Schatten, der ihn von der Flaeche
// abhebt.
struct AccentCircleButton: View {
    let systemImage: String
    let accent: Color
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: InputBarStyle.buttonSymbolSize, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: InputBarStyle.buttonSize, height: InputBarStyle.buttonSize)
                .background(background, in: Circle())
                .shadow(color: shadowColor, radius: 8, y: 4)
                .contentTransition(.symbolEffect(.replace))
        }
        .disabled(!isEnabled)
    }

    private var background: LinearGradient {
        let base = isEnabled ? accent : Color.secondary.opacity(0.35)
        return LinearGradient(
            colors: [base, base.opacity(0.8)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var shadowColor: Color {
        isEnabled ? accent.opacity(0.3) : .clear
    }
}
