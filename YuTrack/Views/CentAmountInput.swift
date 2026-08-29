import SwiftUI
import UIKit

struct CentAmountInput: View {
    @Binding var cents: Int
    var fontSize: CGFloat = 48
    // Steht schon ein Betrag da - etwa aus einem gelesenen Beleg - waere die Tastatur nur im Weg.
    var autoFocus: Bool = true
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
            CentDigitField(cents: $cents, isFocused: $isFocused, onNext: onNext)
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
    let onNext: (() -> Void)?
    
    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.keyboardType = .numberPad
        textField.text = String(cents)
        textField.delegate = context.coordinator
        textField.inputAccessoryView = context.coordinator.makeAccessoryToolbar()
        textField.addTarget(
            context.coordinator,
            action: #selector(Coordinator.textDidChange(_:)),
            for: .editingChanged
        )
        return textField
    }
    
    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.onNext = onNext
        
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
        Coordinator(cents: $cents, isFocused: $isFocused, onNext: onNext)
    }
    
    final class Coordinator: NSObject, UITextFieldDelegate {
        @Binding private var cents: Int
        private let isFocused: Binding<Bool>
        var onNext: (() -> Void)?
        
        init(cents: Binding<Int>, isFocused: Binding<Bool>, onNext: (() -> Void)?) {
            _cents = cents
            self.isFocused = isFocused
            self.onNext = onNext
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
        
        func makeAccessoryToolbar() -> UIToolbar {
            let toolbar = UIToolbar()
            toolbar.sizeToFit()
            let action = onNext == nil
                ? UIBarButtonItem(
                    title: String(localized: "Fertig"),
                    style: .plain,
                    target: self,
                    action: #selector(dismissTapped)
                )
                : UIBarButtonItem(
                    title: String(localized: "Weiter"),
                    style: .prominent,
                    target: self,
                    action: #selector(nextTapped)
                )
            toolbar.items = [UIBarButtonItem(systemItem: .flexibleSpace), action]
            return toolbar
        }
        
        @objc private func dismissTapped() {
            isFocused.wrappedValue = false
        }
        
        @objc private func nextTapped() {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
            onNext?()
        }
        
        @objc func textDidChange(_ textField: UITextField) {
            cents = Self.digitValue(of: textField.text)
        }
    }
}

#Preview {
    CentAmountInputPreview()
}

private struct CentAmountInputPreview: View {
    @State private var cents = 1234
    
    var body: some View {
        CentAmountInput(cents: $cents)
    }
}
