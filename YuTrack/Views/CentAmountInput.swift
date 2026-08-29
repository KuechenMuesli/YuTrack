import SwiftUI
import UIKit

struct CentAmountInput: View {
    @Binding var cents: Int
    var fontSize: CGFloat = 48
    // Steht schon ein Betrag da - etwa aus einem gelesenen Beleg - waere die Tastatur nur im Weg.
    var autoFocus: Bool = true
    var accent: Color
    var onNext: (() -> Void)?
    @State private var isFocused = false
    
    private var formattedAmount: String {
        let euros = Double(cents) / 100.0
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "EUR"
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: euros)) ?? "0,00 €"
    }
    
    var body: some View {
        ZStack {
            CentDigitField(cents: $cents, isFocused: $isFocused, accent: accent, onNext: onNext)
                .opacity(0)
                .frame(width: 1, height: 1)
            
            Text(formattedAmount)
                .font(.system(size: fontSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .onTapGesture {
                    isFocused = true
                }
        }
        .onAppear {
            if autoFocus {
                isFocused = true
            }
        }
    }
}

private struct CentDigitField: UIViewRepresentable {
    @Binding var cents: Int
    @Binding var isFocused: Bool
    let accent: Color
    let onNext: (() -> Void)?
    
    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.keyboardType = .numberPad
        textField.text = String(cents)
        textField.delegate = context.coordinator
        textField.inputAccessoryView = context.coordinator.accessoryView
        textField.addTarget(
            context.coordinator,
            action: #selector(Coordinator.textDidChange(_:)),
            for: .editingChanged
        )
        return textField
    }
    
    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.onNext = onNext
        context.coordinator.refreshAccessory(accent: accent, hasNext: onNext != nil)
        
        if Coordinator.digitValue(of: uiView.text) != cents {
            uiView.text = String(cents)
        }
        
        if isFocused, !uiView.isFirstResponder {
            DispatchQueue.main.async {
                uiView.becomeFirstResponder()
            }
        } else if !isFocused, uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(cents: $cents, isFocused: $isFocused, accent: accent, onNext: onNext)
    }
    
    final class Coordinator: NSObject, UITextFieldDelegate {
        @Binding private var cents: Int
        private let isFocused: Binding<Bool>
        var onNext: (() -> Void)?
        
        let accessoryView = CentKeyboardAccessoryView()
        
        init(cents: Binding<Int>, isFocused: Binding<Bool>, accent: Color, onNext: (() -> Void)?) {
            _cents = cents
            self.isFocused = isFocused
            self.onNext = onNext
            super.init()
            refreshAccessory(accent: accent, hasNext: onNext != nil)
        }
        
        func refreshAccessory(accent: Color, hasNext: Bool) {
            accessoryView.update(
                title: hasNext ? "Weiter" : "Fertig",
                isPrimary: hasNext,
                accent: accent,
                action: { [weak self] in
                    guard let self else { return }
                    if hasNext {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
                        self.onNext?()
                    } else {
                        self.isFocused.wrappedValue = false
                    }
                }
            )
        }
        
        static func digitValue(of text: String?) -> Int {
            Int((text ?? "").filter(\.isNumber)) ?? 0
        }
        
        func textFieldDidBeginEditing(_ textField: UITextField) {
            isFocused.wrappedValue = true
        }
        
        func textFieldDidEndEditing(_ textField: UITextField) {
            isFocused.wrappedValue = false
        }
        
        @objc func textDidChange(_ textField: UITextField) {
            cents = Self.digitValue(of: textField.text)
        }
    }
}

private struct CentKeyboardBar: View {
    let title: LocalizedStringResource
    let isPrimary: Bool
    let accent: Color
    let action: () -> Void
    
    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(.body.weight(.semibold))
                        
                        if isPrimary {
                            Image(systemName: "chevron.down")
                                .font(.footnote.weight(.bold))
                        }
                    }
                    .foregroundStyle(isPrimary ? accent : Color.primary)
                    .frame(width: keyWidth(in: geometry.size.width), height: 42)
                    .background(
                        Color(uiColor: .secondarySystemFill),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }
            .frame(maxHeight: .infinity)
            .padding(.horizontal, keyInset)
        }
    }
    
    private var keyInset: CGFloat { 6 }
    
    private func keyWidth(in totalWidth: CGFloat) -> CGFloat {
        let spacing: CGFloat = 6
        let available = totalWidth - keyInset * 2 - spacing * 2
        return max(96, available / 3)
    }
}

final class CentKeyboardAccessoryView: UIInputView {
    private let hostingController: UIHostingController<CentKeyboardBar>
    
    init() {
        hostingController = UIHostingController(
            rootView: CentKeyboardBar(title: "Weiter", isPrimary: true, accent: .accentColor, action: {})
        )
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 54), inputViewStyle: .keyboard)
        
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
        title: LocalizedStringResource,
        isPrimary: Bool,
        accent: Color,
        action: @escaping () -> Void
    ) {
        hostingController.rootView = CentKeyboardBar(
            title: title,
            isPrimary: isPrimary,
            accent: accent,
            action: action
        )
    }
}

#Preview {
    CentAmountInputPreview()
}

private struct CentAmountInputPreview: View {
    @State private var cents = 1234
    
    var body: some View {
        CentAmountInput(cents: $cents, accent: .orange, onNext: {})
    }
}
