import Foundation
import HealthKit
import SwiftData

// Die Gegenrichtung zu `HealthProfileService`: was in YuTrack getrackt wird, geht nach Health --
// Kalorien und Makros je Mahlzeit, dazu jedes selbst erfasste Gewicht. Gewicht, das aus Health
// kam, bleibt hier aussen vor; es zurueckzuschreiben hiesse, Health die eigenen Daten noch einmal
// unterzuschieben.
@MainActor
final class HealthExportService {
    static let shared = HealthExportService()

    private let healthStore = HKHealthStore()
    private var isRunning = false

    private init() {}

    static var isSupported: Bool {
        HKHealthStore.isHealthDataAvailable()
            && Bundle.main.object(forInfoDictionaryKey: "NSHealthUpdateUsageDescription") != nil
    }

    func requestAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw HealthProfileError.unavailable
        }
        guard Bundle.main.object(forInfoDictionaryKey: "NSHealthUpdateUsageDescription") != nil else {
            throw HealthProfileError.missingConfiguration
        }

        let types = Self.sampleTypes
        try await healthStore.requestAuthorization(toShare: types, read: types)
    }

    // `verifyingHealthContents` fragt zusaetzlich ab, was von der App bereits in Health steht --
    // erst damit lassen sich geloeschte Eintraege dort wieder entfernen. Das geht ueber den
    // gesamten eigenen Bestand und laeuft deshalb beim Start, nicht bei jedem Wechsel nach vorn.
    func exportIfEnabled(in modelContext: ModelContext, verifyingHealthContents: Bool = false) async {
        guard Self.isSupported, !isRunning else { return }

        MainThreadHangWatch.note("Health-Export: Einstellungen lesen")
        let settings = MainThreadCost.measure("Health-Export: Einstellungen lesen") {
            try? modelContext.fetch(
                FetchDescriptor<UserSettings>(predicate: #Predicate { $0.id == "singleton" })
            )
        }
        guard settings?.first?.healthExportEnabled == true else { return }

        isRunning = true
        defer { isRunning = false }

        await export(in: modelContext, verifying: verifyingHealthContents)
    }

    private func export(in modelContext: ModelContext, verifying: Bool) async {
        MainThreadHangWatch.note("Health-Export: Berechtigungen")
        let authorized = Self.authorizedKinds(in: healthStore)
        guard !authorized.isEmpty else { return }

        MainThreadHangWatch.note("Health-Export: Bestand lesen")
        let foods = (try? modelContext.fetch(FetchDescriptor<FoodLog>())) ?? []
        // Was aus Health kam, geht nicht zurueck -- sonst schriebe die App fremde Messungen als
        // eigene noch einmal hinein.
        let weights = ((try? modelContext.fetch(FetchDescriptor<WeightLog>())) ?? [])
            .filter { $0.source != HealthDataSync.source }

        let scope = Self.scopeToken(for: authorized)
        var desired: [HealthExportEntry] = []
        var stored: [UUID: String] = [:]
        var foodsByID: [UUID: FoodLog] = [:]
        var weightsByID: [UUID: WeightLog] = [:]

        if authorized.contains(.energy) {
            for log in foods where log.calories > 0 {
                desired.append(HealthExportEntry(id: log.id, fingerprint: fingerprint(for: log) + scope))
                stored[log.id] = log.healthSyncFingerprint
                foodsByID[log.id] = log
            }
        }

        if authorized.contains(.bodyMass) {
            for log in weights where log.weightKilograms > 0 {
                desired.append(HealthExportEntry(id: log.id, fingerprint: fingerprint(for: log) + scope))
                stored[log.id] = log.healthSyncFingerprint
                weightsByID[log.id] = log
            }
        }

        MainThreadHangWatch.note("Health-Export: Health lesen")
        let plan = HealthExportPlanner.plan(
            desired: desired,
            stored: stored,
            presentInHealth: verifying ? await presentIdentifiers(authorized: authorized) : nil
        )
        guard !plan.isEmpty else { return }
        MainThreadHangWatch.note("Health-Export: schreiben (\(plan.save.count) neu, \(plan.delete.count) weg)")

        let version = Int(Date().timeIntervalSince1970)
        var objects: [HKObject] = []
        for id in plan.save {
            if let log = foodsByID[id] {
                objects.append(contentsOf: samples(for: log, authorized: authorized, version: version))
            } else if let log = weightsByID[id] {
                objects.append(contentsOf: samples(for: log, version: version))
            }
        }

        if !objects.isEmpty {
            do {
                try await healthStore.save(objects)
                for id in plan.save {
                    if let log = foodsByID[id] {
                        log.healthSyncFingerprint = fingerprint(for: log) + scope
                    } else if let log = weightsByID[id] {
                        log.healthSyncFingerprint = fingerprint(for: log) + scope
                    }
                }
                try? modelContext.save()
            } catch {
                return
            }
        }

        await delete(plan.delete, authorized: authorized)
    }

    // Health beantwortet eine verweigerte Leseerlaubnis mit einer leeren Antwort statt mit einem
    // Fehler. Ein leeres Ergebnis heisst deshalb "unbekannt", nicht "nichts vorhanden" -- sonst
    // haette eine entzogene Leseerlaubnis den ganzen Health-Bestand der App geloescht.
    private func presentIdentifiers(authorized: Set<HealthExportKind>) async -> Set<UUID>? {
        var found: Set<UUID> = []
        let ownSource = HKQuery.predicateForObjects(from: HKSource.default())

        for kind in authorized {
            guard let type = Self.quantityType(for: kind) else { continue }
            let descriptor = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: type, predicate: ownSource)],
                sortDescriptors: [],
                limit: HKObjectQueryNoLimit
            )
            guard let samples = try? await descriptor.result(for: healthStore) else { continue }
            for sample in samples {
                guard let identifier = sample.metadata?[HKMetadataKeySyncIdentifier] as? String,
                      let id = HealthExportPlanner.logID(fromSyncIdentifier: identifier)
                else { continue }
                found.insert(id)
            }
        }

        return found.isEmpty ? nil : found
    }

    private func delete(_ ids: [UUID], authorized: Set<HealthExportKind>) async {
        guard !ids.isEmpty else { return }

        let identifiers = ids.flatMap { id in
            HealthExportKind.allCases.map { HealthExportPlanner.syncIdentifier(for: id, kind: $0) }
        }
        let predicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeySyncIdentifier,
            allowedValues: identifiers
        )

        for kind in authorized {
            guard let type = Self.quantityType(for: kind) else { continue }
            _ = try? await healthStore.deleteObjects(of: type, predicate: predicate)
        }
    }

    private func fingerprint(for log: FoodLog) -> String {
        HealthExportPlanner.foodFingerprint(
            calories: log.calories,
            proteinGrams: log.proteinGrams,
            fatGrams: log.fatGrams,
            carbohydrateGrams: log.carbohydrateGrams,
            date: log.date,
            name: log.name
        )
    }

    private func fingerprint(for log: WeightLog) -> String {
        HealthExportPlanner.weightFingerprint(weightKilograms: log.weightKilograms, date: log.date)
    }

    private func samples(for log: FoodLog, authorized: Set<HealthExportKind>, version: Int) -> [HKObject] {
        var result: [HKObject] = []

        func append(_ kind: HealthExportKind, _ quantity: HKQuantity?) {
            guard authorized.contains(kind),
                  let quantity,
                  let type = Self.quantityType(for: kind)
            else { return }

            result.append(
                HKQuantitySample(
                    type: type,
                    quantity: quantity,
                    start: log.date,
                    end: log.date,
                    metadata: [
                        HKMetadataKeySyncIdentifier: HealthExportPlanner.syncIdentifier(for: log.id, kind: kind),
                        HKMetadataKeySyncVersion: version,
                        HKMetadataKeyFoodType: log.name
                    ]
                )
            )
        }

        append(.energy, HKQuantity(unit: .kilocalorie(), doubleValue: Double(log.calories)))
        append(.protein, log.proteinGrams.map { HKQuantity(unit: .gram(), doubleValue: $0) })
        append(.fat, log.fatGrams.map { HKQuantity(unit: .gram(), doubleValue: $0) })
        append(.carbohydrates, log.carbohydrateGrams.map { HKQuantity(unit: .gram(), doubleValue: $0) })
        return result
    }

    private func samples(for log: WeightLog, version: Int) -> [HKObject] {
        guard let type = Self.quantityType(for: .bodyMass) else { return [] }

        return [
            HKQuantitySample(
                type: type,
                quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: log.weightKilograms),
                start: log.date,
                end: log.date,
                metadata: [
                    HKMetadataKeySyncIdentifier: HealthExportPlanner.syncIdentifier(for: log.id, kind: .bodyMass),
                    HKMetadataKeySyncVersion: version
                ]
            )
        ]
    }

    // Die erlaubten Arten stecken im Fingerabdruck: erlaubt der Nutzer spaeter zusaetzlich Protein,
    // aendert sich der Fingerabdruck und die Eintraege laufen noch einmal durch den Export. Ohne
    // das galten sie als geschrieben, und das Protein waere nie nachgereicht worden.
    private static func scopeToken(for authorized: Set<HealthExportKind>) -> String {
        "|auth:" + authorized.map(\.rawValue).sorted().joined(separator: ",")
    }

    private static func authorizedKinds(in store: HKHealthStore) -> Set<HealthExportKind> {
        var result: Set<HealthExportKind> = []
        for kind in HealthExportKind.allCases {
            guard let type = quantityType(for: kind) else { continue }
            if store.authorizationStatus(for: type) == .sharingAuthorized {
                result.insert(kind)
            }
        }
        return result
    }

    private static var sampleTypes: Set<HKSampleType> {
        Set(HealthExportKind.allCases.compactMap { quantityType(for: $0) })
    }

    private static func quantityType(for kind: HealthExportKind) -> HKQuantityType? {
        switch kind {
        case .energy: HKQuantityType.quantityType(forIdentifier: .dietaryEnergyConsumed)
        case .protein: HKQuantityType.quantityType(forIdentifier: .dietaryProtein)
        case .fat: HKQuantityType.quantityType(forIdentifier: .dietaryFatTotal)
        case .carbohydrates: HKQuantityType.quantityType(forIdentifier: .dietaryCarbohydrates)
        case .bodyMass: HKQuantityType.quantityType(forIdentifier: .bodyMass)
        }
    }
}
