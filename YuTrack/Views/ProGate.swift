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

// Der Platzhalter, solange es nichts zu kaufen gibt. Er sagt, was dazugehoert, und was gerade
// nicht geht -- ein Knopf, der ein Kaufblatt verspricht, das es noch nicht gibt, waere schlimmer
// als keiner.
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

                VStack(spacing: 10) {
                    Button {
                    } label: {
                        Text("Bald verfügbar")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(true)

                    Text("Einkaufslisten und Finanzgruppen bleiben kostenlos, wenn du eingeladen wirst: Je Mitglied mit Pro haben dort drei Personen ohne Pro Platz.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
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
