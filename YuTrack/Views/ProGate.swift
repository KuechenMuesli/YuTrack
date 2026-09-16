import StoreKit
import SwiftUI

// Die Schranke vor einem bezahlten Bereich.
//
// Anders als `FinanceLockGate` wird der Inhalt hier **nicht** dahinter aufgebaut: dort geht es um
// Sekunden zwischen Sperre und Freigabe, hier um einen Zustand, der sich im laufenden Betrieb
// praktisch nie aendert. Einen ganzen Kalorien- oder Finanzbereich samt seiner Abfragen fuer
// jemanden zu bauen, der ihn nicht zu sehen bekommt, waere Arbeit fuer nichts.
struct ProGate<Content: View>: View {
    let feature: PaidFeature
    let accent: Color
    @ViewBuilder var content: () -> Content

    @Environment(EntitlementController.self) private var entitlement

    var body: some View {
        if entitlement.allows(feature) {
            content()
        } else {
            ProPaywallView(highlighted: feature, accent: accent)
        }
    }
}

// Das Kaufblatt. Es sagt, was dazugehoert, zeigt die Laufzeiten mit Preis und kauft ueber die
// SwiftUI-Aktion `purchase`; was danach mit dem Kauf geschieht, steht in `ProStore`.
struct ProPaywallView: View {
    let highlighted: PaidFeature
    let accent: Color

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 12) {
                    Image(systemName: highlighted.systemImage)
                        .font(.system(size: 52))
                        .foregroundStyle(accent)

                    Text(highlighted.title)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)

                    Text("Dieser Bereich gehört zu YuTrack Pro.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 40)

                VStack(alignment: .leading, spacing: 16) {
                    ForEach(PaidFeature.allCases) { feature in
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feature.title)
                                    .font(.subheadline.weight(.semibold))
                                Text(feature.explanation)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: feature.systemImage)
                                .foregroundStyle(accent)
                                .frame(width: 26)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))

                ProPurchaseSection(accent: accent)

                VStack(spacing: 8) {
                    Text("Einkaufslisten und Finanzgruppen bleiben kostenlos, wenn du eingeladen wirst: Je Mitglied mit Pro haben dort drei Personen ohne Pro Platz.")
                    Text("Das Abo verlängert sich automatisch, bis du es in den Einstellungen deiner Apple-ID kündigst.")
                    // Beide Links verlangt Apple im Kaufblatt (Richtlinie 3.1.2): Apples
                    // Standard-EULA und die eigene Datenschutzerklaerung.
                    HStack(spacing: 16) {
                        Link("Nutzungsbedingungen", destination: LegalLinks.termsOfUse)
                        Link("Datenschutzerklärung", destination: LegalLinks.privacyPolicy())
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }
            // Auf dem iPad nicht ueber die volle Breite ziehen -- ein Fliesstext, der ueber 1000
            // Punkte laeuft, liest sich nicht mehr.
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }
}

private struct ProPurchaseSection: View {
    let accent: Color

    @Environment(ProStore.self) private var store
    @Environment(EntitlementController.self) private var entitlement
    @Environment(\.purchase) private var purchase
    @State private var selectedProductID: String?
    @State private var showsManageSubscriptions = false

    private var selectedProduct: Product? {
        store.products.first { $0.id == selectedProductID } ?? store.products.last
    }

    var body: some View {
        VStack(spacing: 12) {
            if entitlement.hasSubscription && entitlement.isEnforced {
                Label("YuTrack Pro ist aktiv", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                Button("Abo verwalten") {
                    showsManageSubscriptions = true
                }
                .buttonStyle(.bordered)
            } else if store.products.isEmpty {
                if store.activity == .loading || !store.loadFailed {
                    ProgressView()
                        .padding(.vertical, 12)
                } else {
                    Text("Die Preise konnten gerade nicht geladen werden.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let reason = store.loadFailure {
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                    }
                    Button("Erneut versuchen") {
                        Task { await store.loadProducts(force: true) }
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                ForEach(store.products, id: \.id) { product in
                    ProProductRow(
                        product: product,
                        isSelected: product.id == selectedProduct?.id,
                        accent: accent
                    ) {
                        selectedProductID = product.id
                    }
                }

                Button {
                    guard let product = selectedProduct else { return }
                    Task {
                        await store.purchase(product) { options in
                            try await purchase(product, options: options)
                        }
                    }
                } label: {
                    ProBuyLabel(product: selectedProduct, isPurchasing: store.activity != .idle)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isBusy || selectedProduct == nil)
            }

            Button("Käufe wiederherstellen") {
                Task { await store.restore() }
            }
            .font(.footnote)
            .disabled(store.isBusy)

            if let message = store.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .task { await store.loadProducts() }
        .manageSubscriptionsSheet(isPresented: $showsManageSubscriptions)
    }
}

private struct ProProductRow: View {
    let product: Product
    let isSelected: Bool
    let accent: Color
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(product.displayName)
                        .font(.subheadline.weight(.semibold))
                    if let detail = ProPeriodText.detail(for: product) {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(product.displayPrice)
                        .font(.subheadline.weight(.semibold))
                    if let period = ProPeriodText.label(for: product) {
                        Text(period)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? accent : Color.secondary)
            }
            .foregroundStyle(.primary)
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isSelected ? accent : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct ProBuyLabel: View {
    let product: Product?
    let isPurchasing: Bool

    var body: some View {
        VStack(spacing: 2) {
            if isPurchasing {
                ProgressView()
                    .tint(.white)
            } else {
                Text("Abonnieren")
                    .font(.body.weight(.semibold))
                if let product {
                    HStack(spacing: 4) {
                        Text(product.displayPrice)
                        if let period = ProPeriodText.label(for: product) {
                            Text(period)
                        }
                    }
                    .font(.caption)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

// Die Laufzeit in Worten. StoreKit kennt Einheit und Anzahl, aber keinen Satz dazu.
private enum ProPeriodText {
    static func label(for product: Product) -> LocalizedStringResource? {
        guard let period = product.subscription?.subscriptionPeriod else { return nil }
        switch (period.unit, period.value) {
        case (.week, 1): return "pro Woche"
        case (.month, 1): return "pro Monat"
        case (.year, 1): return "pro Jahr"
        default: return nil
        }
    }

    // Beim Jahresabo der Preis je Monat, damit sich die beiden Laufzeiten vergleichen lassen.
    static func detail(for product: Product) -> String? {
        guard let period = product.subscription?.subscriptionPeriod,
              period.unit == .year, period.value == 1
        else { return nil }
        let monthly = (product.price / 12).formatted(product.priceFormatStyle)
        return String(format: String(localized: "entspricht %@ im Monat"), monthly)
    }
}
