import SwiftUI
import UIKit

struct CentAmountInput<KeyboardLeading: View>: View {
    @Binding var cents: Int
    var fontSize: CGFloat = 48
    // Steht schon ein Betrag da - etwa aus einem gelesenen Beleg - waere die Tastatur nur im Weg.
    var autoFocus: Bool = true
    var onNext: (() -> Void)?
    // Zusatz links in der Tastaturleiste. Er gehoert hier hinein und nicht in eine zweite
    // `.toolbar(placement: .keyboard)` beim Aufrufer: SwiftUI fasst die Leisten einer Hierarchie
    // ohnehin zu einer zusammen, und nur hier haengt die Sichtbarkeit am Fokus dieses Feldes.
    @ViewBuilder var keyboardLeading: () -> KeyboardLeading
    @FocusState private var isFocused: Bool
    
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
            TextField("", value: $cents, formatter: CentFormatter())
                .keyboardType(.numberPad)
                .focused($isFocused)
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
        // Leer, sobald ein anderes Feld den Fokus hat: SwiftUI fasst sonst die Tastaturleisten
        // aller Felder einer Hierarchie zu einer einzigen zusammen.
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if isFocused {
                    keyboardLeading()

                    Spacer()
                    
                    if let onNext {
                        Button("Weiter") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
                            onNext()
                        }
                    } else {
                        Button("Fertig") {
                            isFocused = false
                        }
                    }
                }
            }
        }
    }
}

extension CentAmountInput where KeyboardLeading == EmptyView {
    init(
        cents: Binding<Int>,
        fontSize: CGFloat = 48,
        autoFocus: Bool = true,
        onNext: (() -> Void)? = nil
    ) {
        self.init(
            cents: cents,
            fontSize: fontSize,
            autoFocus: autoFocus,
            onNext: onNext,
            keyboardLeading: { EmptyView() }
        )
    }
}

private class CentFormatter: Formatter {
    override func string(for obj: Any?) -> String? {
        guard let cents = obj as? Int else { return nil }
        return String(cents)
    }
    
    override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for string: String, errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        let digits = string.filter { $0.isNumber }
        if let intValue = Int(digits) {
            obj?.pointee = intValue as AnyObject
        } else {
            obj?.pointee = 0 as AnyObject
        }
        return true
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
