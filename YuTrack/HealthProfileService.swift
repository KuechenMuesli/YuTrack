import Foundation
import HealthKit

struct ImportedHealthWeightSample {
    let weightKilograms: Double
    let date: Date
}

struct ImportedHealthProfile {
    let weightKilograms: Double?
    let weightSamples: [ImportedHealthWeightSample]
    let heightCentimeters: Double?
    let ageYears: Int?
    let sex: ProfileSex?
}

enum HealthProfileError: LocalizedError {
    case unavailable
    case missingConfiguration
    case noReadableData

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return String(localized: "Health-Daten sind auf diesem Geraet nicht verfuegbar.")
        case .missingConfiguration:
            return String(localized: "HealthKit ist im Target noch nicht vollstaendig konfiguriert. Aktiviere HealthKit und setze NSHealthShareUsageDescription.")
        case .noReadableData:
            return String(localized: "Es konnten keine Health-Daten gelesen werden. Pruefe die Health-Berechtigungen.")
        }
    }
}

struct HealthProfileService {
    private let healthStore = HKHealthStore()

    func importProfile() async throws -> ImportedHealthProfile {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw HealthProfileError.unavailable
        }

        guard Bundle.main.object(forInfoDictionaryKey: "NSHealthShareUsageDescription") != nil else {
            throw HealthProfileError.missingConfiguration
        }

        let readTypes = Self.readTypes
        try await healthStore.requestAuthorization(toShare: [], read: readTypes)

        async let weightSamples = quantitySamples(identifier: .bodyMass, unit: .gramUnit(with: .kilo))
        async let height = latestQuantity(identifier: .height, unit: .meterUnit(with: .centi))

        let importedWeightSamples = try await weightSamples
        let imported = ImportedHealthProfile(
            weightKilograms: importedWeightSamples.last?.weightKilograms,
            weightSamples: importedWeightSamples,
            heightCentimeters: try await height,
            ageYears: ageFromHealthStore(),
            sex: sexFromHealthStore()
        )

        guard !imported.weightSamples.isEmpty || imported.heightCentimeters != nil || imported.ageYears != nil || imported.sex != nil else {
            throw HealthProfileError.noReadableData
        }

        return imported
    }

    private static var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = []
        if let bodyMass = HKObjectType.quantityType(forIdentifier: .bodyMass) {
            types.insert(bodyMass)
        }
        if let height = HKObjectType.quantityType(forIdentifier: .height) {
            types.insert(height)
        }
        if let dateOfBirth = HKObjectType.characteristicType(forIdentifier: .dateOfBirth) {
            types.insert(dateOfBirth)
        }
        if let biologicalSex = HKObjectType.characteristicType(forIdentifier: .biologicalSex) {
            types.insert(biologicalSex)
        }
        return types
    }

    private func latestQuantity(identifier: HKQuantityTypeIdentifier, unit: HKUnit) async throws -> Double? {
        guard let quantityType = HKObjectType.quantityType(forIdentifier: identifier) else { return nil }

        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: quantityType)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )

        let samples = try await descriptor.result(for: healthStore)
        return samples.first?.quantity.doubleValue(for: unit)
    }

    private func quantitySamples(identifier: HKQuantityTypeIdentifier, unit: HKUnit) async throws -> [ImportedHealthWeightSample] {
        guard let quantityType = HKObjectType.quantityType(forIdentifier: identifier) else { return [] }

        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: quantityType)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .forward)],
            limit: HKObjectQueryNoLimit
        )

        let samples = try await descriptor.result(for: healthStore)
        return samples.map { sample in
            ImportedHealthWeightSample(
                weightKilograms: sample.quantity.doubleValue(for: unit),
                date: sample.endDate
            )
        }
    }

    private func ageFromHealthStore() -> Int? {
        guard let birthDateComponents = try? healthStore.dateOfBirthComponents(),
              let birthDate = Calendar.current.date(from: birthDateComponents) else {
            return nil
        }

        return Calendar.current.dateComponents([.year], from: birthDate, to: Date()).year
    }

    private func sexFromHealthStore() -> ProfileSex? {
        guard let biologicalSex = try? healthStore.biologicalSex().biologicalSex else {
            return nil
        }

        switch biologicalSex {
        case .female:
            return .female
        case .male:
            return .male
        case .other:
            return .other
        default:
            return nil
        }
    }
}
