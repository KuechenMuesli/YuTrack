import SwiftUI
import UIKit

nonisolated struct InputSuggestion: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String?

    init(id: String, title: String, detail: String? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
    }
}

nonisolated enum SuggestionMatcher {
    static func normalized(_ value: String) -> String {
        value
            .localizedLowercase
            .replacingOccurrences(of: "ä", with: "ae")
            .replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue")
            .replacingOccurrences(of: "ß", with: "ss")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func matches(
        _ candidates: [InputSuggestion],
        query: String,
        limit: Int = 12
    ) -> [InputSuggestion] {
        let normalizedQuery = normalized(query)
        guard !normalizedQuery.isEmpty else { return Array(candidates.prefix(limit)) }

        return candidates
            .enumerated()
            .compactMap { index, candidate -> (suggestion: InputSuggestion, score: Int, order: Int)? in
                guard let score = score(of: normalized(candidate.title), against: normalizedQuery) else {
                    return nil
                }
                return (candidate, score, index)
            }
            .sorted { lhs, rhs in
                lhs.score == rhs.score ? lhs.order < rhs.order : lhs.score < rhs.score
            }
            .prefix(limit)
            .map(\.suggestion)
    }

    private static func score(of candidate: String, against query: String) -> Int? {
        guard !candidate.isEmpty else { return nil }
        if candidate == query { return 0 }
        if candidate.hasPrefix(query) { return 1 }
        if candidate.split(separator: " ").contains(where: { $0.hasPrefix(query) }) { return 2 }
        if candidate.contains(query) { return 3 }
        return nil
    }
}

// Die Chips ueber der Tastatur -- dieselbe Reihe in der Einkaufsliste, bei den Buchungstiteln
// und bei den Prozentvorschlaegen der Gruppen. `onDone` haengt rechts ein "Fertig" an, fuer
// Zifferntastaturen ohne Eingabetaste.
struct SuggestionChipsRow: View {
    let suggestions: [InputSuggestion]
    let accent: Color
    let onSelect: (InputSuggestion) -> Void
    var onDone: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(suggestions) { suggestion in
                        Button {
                            onSelect(suggestion)
                        } label: {
                            HStack(spacing: 6) {
                                Text(suggestion.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)

                                if let detail = suggestion.detail {
                                    Text(detail)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(accent)
                                }
                            }
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxHeight: .infinity)
            }

            // Wie ein Chip gebaut, nicht als System-Knopf: der bekam in der Tastaturleiste
            // weder Farbe noch Beruehrungen ab.
            if let onDone {
                Button(action: onDone) {
                    Text("Fertig")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .padding(.trailing, 12)
            }
        }
    }
}

final class SuggestionInputAccessoryView: UIInputView {
    private let hostingController: UIHostingController<SuggestionChipsRow>

    init(background: UIColor?) {
        hostingController = UIHostingController(
            rootView: SuggestionChipsRow(suggestions: [], accent: .accentColor, onSelect: { _ in })
        )
        super.init(
            frame: CGRect(x: 0, y: 0, width: 0, height: 44),
            inputViewStyle: background == nil ? .keyboard : .default
        )

        if let background {
            backgroundColor = background
        }
        autoresizingMask = .flexibleWidth
        hostingController.safeAreaRegions = []
        hostingController.view.backgroundColor = .clear
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        suggestions: [InputSuggestion],
        accent: Color,
        onSelect: @escaping (InputSuggestion) -> Void,
        onDone: (() -> Void)? = nil
    ) {
        hostingController.rootView = SuggestionChipsRow(
            suggestions: suggestions,
            accent: accent,
            onSelect: onSelect,
            onDone: onDone
        )
    }
}

final class SuggestionAccessoryController {
    private var accessoryView: SuggestionInputAccessoryView?

    func apply(
        suggestions: [InputSuggestion],
        accent: Color,
        background: UIColor?,
        to textField: UITextField,
        onSelect: @escaping (InputSuggestion) -> Void,
        onDone: (() -> Void)? = nil
    ) {
        guard !suggestions.isEmpty || onDone != nil else {
            guard textField.inputAccessoryView != nil else { return }
            textField.inputAccessoryView = nil
            reloadIfNeeded(textField)
            return
        }

        let bar = accessoryView ?? SuggestionInputAccessoryView(background: background)
        accessoryView = bar
        bar.update(suggestions: suggestions, accent: accent, onSelect: onSelect, onDone: onDone)

        guard textField.inputAccessoryView !== bar else { return }
        textField.inputAccessoryView = bar
        reloadIfNeeded(textField)
    }

    private func reloadIfNeeded(_ textField: UITextField) {
        guard textField.isFirstResponder else { return }
        textField.reloadInputViews()
    }
}

struct SuggestionTextField: UIViewRepresentable {
    let placeholder: LocalizedStringResource
    @Binding var text: String
    let isFocused: Binding<Bool>?
    let suggestions: [InputSuggestion]
    let accent: Color
    let onSelect: (InputSuggestion) -> Void
    let onSubmit: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.placeholder = String(localized: placeholder)
        textField.borderStyle = .none
        textField.returnKeyType = .done
        textField.font = .preferredFont(forTextStyle: .body)
        textField.adjustsFontForContentSizeCategory = true
        textField.autocorrectionType = .no
        textField.spellCheckingType = .no
        textField.inlinePredictionType = .no
        textField.delegate = context.coordinator
        textField.addTarget(
            context.coordinator,
            action: #selector(Coordinator.textDidChange(_:)),
            for: .editingChanged
        )
        textField.setContentHuggingPriority(.defaultHigh, for: .vertical)
        textField.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return textField
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self

        if uiView.text != text {
            uiView.text = text
        }

        context.coordinator.accessory.apply(
            suggestions: suggestions,
            accent: accent,
            background: nil,
            to: uiView,
            onSelect: onSelect
        )

        guard let isFocused else { return }

        if isFocused.wrappedValue, !uiView.isFirstResponder {
            DispatchQueue.main.async {
                uiView.becomeFirstResponder()
            }
        } else if !isFocused.wrappedValue, uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SuggestionTextField
        let accessory = SuggestionAccessoryController()

        init(parent: SuggestionTextField) {
            self.parent = parent
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            parent.onSubmit()
            return false
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            parent.isFocused?.wrappedValue = true
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            parent.isFocused?.wrappedValue = false
        }

        @objc func textDidChange(_ textField: UITextField) {
            parent.text = textField.text ?? ""
        }
    }
}
