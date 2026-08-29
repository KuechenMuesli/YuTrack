import Foundation

struct FoodNutrition: Hashable {
    let calories: Double?
    let proteinGrams: Double?
    let fatGrams: Double?
    let carbohydrateGrams: Double?

    func scaled(by factor: Double) -> FoodNutrition {
        FoodNutrition(
            calories: calories.map { $0 * factor },
            proteinGrams: proteinGrams.map { $0 * factor },
            fatGrams: fatGrams.map { $0 * factor },
            carbohydrateGrams: carbohydrateGrams.map { $0 * factor }
        )
    }
}

struct FoodServingOption: Identifiable, Hashable {
    let id: String
    let title: String
    let defaultQuantity: Double
    let unit: String
    let gramEquivalent: Double?
    let nutritionPerUnit: FoodNutrition?

    func nutrition(for quantity: Double, nutritionPer100g: FoodNutrition) -> FoodNutrition {
        if let nutritionPerUnit {
            return nutritionPerUnit.scaled(by: quantity)
        }

        guard let gramEquivalent else {
            return FoodNutrition(calories: nil, proteinGrams: nil, fatGrams: nil, carbohydrateGrams: nil)
        }

        return nutritionPer100g.scaled(by: quantity * gramEquivalent / 100)
    }

    var displayTitle: String {
        guard let gramEquivalent, unit.lowercased() != "g" else {
            return title
        }

        return "\(title) (\(gramEquivalent.formattedForServing) g)"
    }

    var defaultServingDescription: String {
        "\(defaultQuantity.formattedForServing) \(displayTitle)"
    }
}

struct ScannedFoodProduct: Identifiable, Hashable {
    let id: UUID
    let name: String
    let barcode: String?
    let brand: String?
    let calories: Int
    let servingDescription: String
    let proteinGrams: Double?
    let fatGrams: Double?
    let carbohydrateGrams: Double?
    let source: FoodProductSource
    let nutritionPer100g: FoodNutrition
    let servingOptions: [FoodServingOption]
    let recipeIngredients: [FoodRecipeIngredient]
    let icon: String?

    init(
        id: UUID = UUID(),
        name: String,
        barcode: String?,
        brand: String?,
        calories: Int,
        servingDescription: String,
        proteinGrams: Double?,
        fatGrams: Double?,
        carbohydrateGrams: Double?,
        source: FoodProductSource,
        nutritionPer100g: FoodNutrition,
        servingOptions: [FoodServingOption],
        recipeIngredients: [FoodRecipeIngredient] = [],
        icon: String? = nil
    ) {
        self.id = id
        self.name = name
        self.barcode = barcode
        self.brand = brand
        self.calories = calories
        self.servingDescription = servingDescription
        self.proteinGrams = proteinGrams
        self.fatGrams = fatGrams
        self.carbohydrateGrams = carbohydrateGrams
        self.source = source
        self.nutritionPer100g = nutritionPer100g
        self.servingOptions = servingOptions
        self.recipeIngredients = recipeIngredients
        self.icon = icon
    }
}

struct FoodRecipeIngredient: Identifiable, Hashable, Codable {
    let id: UUID
    let name: String
    let quantity: Double
    let unit: String
    let calories: Int
    let proteinGrams: Double?
    let fatGrams: Double?
    let carbohydrateGrams: Double?

    init(
        id: UUID = UUID(),
        name: String,
        quantity: Double,
        unit: String,
        calories: Int,
        proteinGrams: Double? = nil,
        fatGrams: Double? = nil,
        carbohydrateGrams: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.calories = calories
        self.proteinGrams = proteinGrams
        self.fatGrams = fatGrams
        self.carbohydrateGrams = carbohydrateGrams
    }
}

extension ScannedFoodProduct {
    static var placeholder: ScannedFoodProduct {
        ScannedFoodProduct(
            name: "",
            barcode: nil,
            brand: nil,
            calories: 0,
            servingDescription: "",
            proteinGrams: nil,
            fatGrams: nil,
            carbohydrateGrams: nil,
            source: .manual,
            nutritionPer100g: FoodNutrition(calories: nil, proteinGrams: nil, fatGrams: nil, carbohydrateGrams: nil),
            servingOptions: []
        )
    }

    var hasCompleteMacros: Bool {
        nutritionPer100g.proteinGrams != nil
            && nutritionPer100g.fatGrams != nil
            && nutritionPer100g.carbohydrateGrams != nil
    }

    var hasPlausibleNutrition: Bool {
        let macroGrams = [
            nutritionPer100g.proteinGrams,
            nutritionPer100g.fatGrams,
            nutritionPer100g.carbohydrateGrams
        ].compactMap { $0 }

        guard macroGrams.allSatisfy({ $0 >= 0 }), macroGrams.reduce(0, +) <= 105 else { return false }
        guard let caloriesPer100g = nutritionPer100g.calories else { return true }
        return caloriesPer100g >= 0 && caloriesPer100g <= 950
    }

    var needsServingEnrichment: Bool {
        guard source == .openFoodFacts, barcode?.isEmpty == false else { return false }
        return servingOptions.allSatisfy { option in
            option.unit.lowercased() == "g" && option.gramEquivalent == 1
        }
    }
}

enum FoodProductSource: String, Hashable {
    case history = "Verlauf"
    case openFoodFacts = "Open Food Facts"
    case manual = "Manuell"
    case recipe = "Rezept"
}

enum FoodProductLookupError: LocalizedError {
    case invalidBarcode
    case invalidSearchTerm
    case productNotFound
    case missingCalories
    case invalidProductData

    var errorDescription: String? {
        switch self {
        case .invalidBarcode:
            return String(localized: "Der Barcode ist ungültig.")
        case .invalidSearchTerm:
            return String(localized: "Der Suchbegriff ist leer.")
        case .productNotFound:
            return String(localized: "Für diese Suche wurde kein Produkt gefunden.")
        case .missingCalories:
            return String(localized: "Für dieses Produkt fehlen Kalorienangaben. Du kannst den Eintrag manuell ergänzen.")
        case .invalidProductData:
            return String(localized: "Die Produktdaten konnten nicht gelesen werden. Du kannst den Eintrag manuell ergänzen.")
        }
    }
}

struct FoodProductLookupService {
    func product(for barcode: String) async throws -> ScannedFoodProduct {
        let cleanedBarcode = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedBarcode.isEmpty,
              let encodedBarcode = cleanedBarcode.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(encodedBarcode).json?fields=code,product_name,product_name_de,brands,nutriments,serving_quantity,serving_size") else {
            throw FoodProductLookupError.invalidBarcode
        }

        let (data, response) = try await URLSession.shared.data(for: Self.request(for: url))
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw FoodProductLookupError.productNotFound
        }

        let result: OpenFoodFactsBarcodeResponse
        do {
            result = try JSONDecoder().decode(OpenFoodFactsBarcodeResponse.self, from: data)
        } catch {
            throw FoodProductLookupError.invalidProductData
        }

        guard result.status == 1, let product = result.product else {
            throw FoodProductLookupError.productNotFound
        }

        return try product.scannedProduct(fallbackBarcode: cleanedBarcode)
    }

    func searchProducts(matching searchTerm: String) async throws -> [ScannedFoodProduct] {
        let cleanedSearchTerm = searchTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedSearchTerm.isEmpty else {
            throw FoodProductLookupError.invalidSearchTerm
        }

        let localizedProducts = Self.filteredAndSorted(
            (try? await searchProductsWithSearchAPI(
                matching: cleanedSearchTerm,
                languageCode: Self.preferredLanguageCode
            )) ?? [],
            for: cleanedSearchTerm
        )
        if !localizedProducts.isEmpty {
            return localizedProducts
        }

        return Self.filteredAndSorted(
            try await searchProductsWithSearchAPI(matching: cleanedSearchTerm, languageCode: nil),
            for: cleanedSearchTerm
        )
    }

    private static var preferredLanguageCode: String? {
        Locale.current.language.languageCode?.identifier
    }

    private func searchProductsWithSearchAPI(
        matching searchTerm: String,
        languageCode: String?
    ) async throws -> [ScannedFoodProduct] {
        var components = URLComponents(string: "https://search.openfoodfacts.org/search")
        var queryItems = [
            URLQueryItem(name: "q", value: searchTerm),
            URLQueryItem(name: "page_size", value: "12")
        ]
        if let languageCode {
            queryItems.append(URLQueryItem(name: "langs", value: languageCode))
        }
        components?.queryItems = queryItems

        guard let url = components?.url else {
            throw FoodProductLookupError.invalidSearchTerm
        }

        let (data, response) = try await URLSession.shared.data(for: Self.request(for: url))
        try Self.validateJSONResponse(response)
        let result = try JSONDecoder().decode(OpenFoodFactsSearchFallbackResponse.self, from: data)

        let products = result.hits.compactMap { product in
            try? product.scannedProduct(fallbackBarcode: nil)
        }

        return await enrichedServingProducts(products)
    }

    private func enrichedServingProducts(_ products: [ScannedFoodProduct]) async -> [ScannedFoodProduct] {
        await withTaskGroup(of: (Int, ScannedFoodProduct).self) { group in
            for (index, product) in products.enumerated() {
                let barcodeForEnrichment = product.needsServingEnrichment ? product.barcode : nil
                group.addTask {
                    guard let barcode = barcodeForEnrichment else {
                        return (index, product)
                    }

                    do {
                        return (index, try await self.product(for: barcode))
                    } catch {
                        return (index, product)
                    }
                }
            }

            var enrichedProducts = Array(repeating: ScannedFoodProduct.placeholder, count: products.count)
            for await (index, product) in group {
                enrichedProducts[index] = product
            }
            return enrichedProducts.filter { !$0.name.isEmpty }
        }
    }

    private static func filteredAndSorted(_ products: [ScannedFoodProduct], for searchTerm: String) -> [ScannedFoodProduct] {
        let normalizedSearch = normalized(searchTerm)
        let searchTokens = normalizedSearch
            .split(separator: " ")
            .map(String.init)
            .filter { !$0.isEmpty }

        let scoredProducts = products.compactMap { product -> (product: ScannedFoodProduct, score: Int)? in
            let normalizedName = normalized(product.name)
            let normalizedBrand = normalized(product.brand ?? "")
            let normalizedBarcode = normalized(product.barcode ?? "")
            let nameContainsSearch = normalizedName.contains(normalizedSearch)
            let brandContainsSearch = !normalizedBrand.isEmpty && normalizedBrand.contains(normalizedSearch)
            let barcodeContainsSearch = !normalizedBarcode.isEmpty && normalizedBarcode.contains(normalizedSearch)
            let allTokensMatch = searchTokens.allSatisfy { token in
                normalizedName.contains(token) || normalizedBrand.contains(token) || normalizedBarcode.contains(token)
            }

            guard nameContainsSearch || brandContainsSearch || barcodeContainsSearch || allTokensMatch else {
                return nil
            }

            guard product.hasPlausibleNutrition else { return nil }

            var score = 0
            if normalizedName == normalizedSearch { score += 1000 }
            if normalizedName.hasPrefix(normalizedSearch) { score += 500 }
            if nameContainsSearch { score += 250 }
            if brandContainsSearch { score += 120 }
            if allTokensMatch { score += 100 }
            if barcodeContainsSearch { score += 80 }
            // Zum Tracken taugt nur, was auch Makros mitbringt - ein Treffer mit blossen Kalorien
            // zwingt zum Nachtragen von Hand.
            if product.hasCompleteMacros { score += 90 }
            score -= min(normalizedName.count, 200)

            return (product, score)
        }
        .sorted { lhs, rhs in
            if lhs.score == rhs.score {
                return lhs.product.name.localizedStandardCompare(rhs.product.name) == .orderedAscending
            }

            return lhs.score > rhs.score
        }

        var seenNames = Set<String>()
        var filteredProducts: [ScannedFoodProduct] = []

        for scoredProduct in scoredProducts {
            let product = scoredProduct.product
            let key = [product.name, product.brand ?? ""]
                .map { Self.normalized($0) }
                .joined(separator: "|")
            guard seenNames.insert(key).inserted else { continue }
            filteredProducts.append(product)
        }

        return Array(filteredProducts.prefix(8))
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("YuTrack/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func validateJSONResponse(_ response: URLResponse) throws {
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode),
              httpResponse.value(forHTTPHeaderField: "Content-Type")?.localizedCaseInsensitiveContains("json") == true else {
            throw FoodProductLookupError.invalidProductData
        }
    }
}

private struct OpenFoodFactsBarcodeResponse: Decodable {
    let status: Int
    let product: OpenFoodFactsProduct?
}

private struct OpenFoodFactsSearchFallbackResponse: Decodable {
    let hits: [OpenFoodFactsProduct]
}

private struct OpenFoodFactsProduct: Decodable {
    let code: String?
    let productName: String?
    let germanProductName: String?
    let brands: String?
    let nutriments: OpenFoodFactsNutriments
    let servingQuantity: String?
    let servingSize: String?

    var displayName: String? {
        let candidates = [germanProductName, productName, brands]
        return candidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    var cleanedBrand: String? {
        brands?
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    func scannedProduct(fallbackBarcode: String?) throws -> ScannedFoodProduct {
        guard let productName = displayName else {
            throw FoodProductLookupError.productNotFound
        }

        let nutritionPer100g = nutriments.nutritionPer100g
        let options = servingOptions(nutritionPer100g: nutritionPer100g)
        guard let defaultOption = options.first else {
            throw FoodProductLookupError.missingCalories
        }

        let defaultNutrition = defaultOption.nutrition(
            for: defaultOption.defaultQuantity,
            nutritionPer100g: nutritionPer100g
        )

        guard let calories = defaultNutrition.calories.roundedInt else {
            throw FoodProductLookupError.missingCalories
        }

        return ScannedFoodProduct(
            name: productName,
            barcode: code ?? fallbackBarcode,
            brand: cleanedBrand,
            calories: calories,
            servingDescription: defaultOption.defaultServingDescription,
            proteinGrams: defaultNutrition.proteinGrams?.roundedForDisplay,
            fatGrams: defaultNutrition.fatGrams?.roundedForDisplay,
            carbohydrateGrams: defaultNutrition.carbohydrateGrams?.roundedForDisplay,
            source: .openFoodFacts,
            nutritionPer100g: nutritionPer100g,
            servingOptions: options
        )
    }

    private func servingOptions(nutritionPer100g: FoodNutrition) -> [FoodServingOption] {
        var options: [FoodServingOption] = []

        if let servingOption = parsedServingOption() {
            options.append(
                FoodServingOption(
                    id: "serving-\(servingOption.unit)",
                    title: servingOption.title,
                    defaultQuantity: servingOption.quantity,
                    unit: servingOption.unit,
                    gramEquivalent: servingOption.gramEquivalent,
                    nutritionPerUnit: nutriments.nutritionPerServing
                )
            )
        } else if let servingNutrition = nutriments.nutritionPerServing {
            options.append(
                FoodServingOption(
                    id: "serving",
                    title: "Portion",
                    defaultQuantity: 1,
                    unit: "Portion",
                    gramEquivalent: nil,
                    nutritionPerUnit: servingNutrition
                )
            )
        }

        if nutritionPer100g.calories != nil {
            options.append(
                FoodServingOption(
                    id: "100g",
                    title: "g",
                    defaultQuantity: 100,
                    unit: "g",
                    gramEquivalent: 1,
                    nutritionPerUnit: nil
                )
            )
        }

        return options.removingDuplicateServings()
    }

    private func parsedServingOption() -> ParsedServingOption? {
        if let servingSize, let parsed = ParsedServingOption(servingSize: servingSize) {
            return parsed
        }

        if let servingQuantity,
           let quantity = Double(servingQuantity.replacingOccurrences(of: ",", with: ".")) {
            return ParsedServingOption(
                title: "Portion",
                quantity: 1,
                unit: "Portion",
                gramEquivalent: quantity
            )
        }

        return nil
    }

    enum CodingKeys: String, CodingKey {
        case code
        case productName = "product_name"
        case germanProductName = "product_name_de"
        case brands
        case nutriments
        case servingQuantity = "serving_quantity"
        case servingSize = "serving_size"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try container.decodeFlexibleStringIfPresent(forKey: .code)
        productName = try container.decodeFlexibleStringIfPresent(forKey: .productName)
        germanProductName = try container.decodeFlexibleStringIfPresent(forKey: .germanProductName)
        brands = try container.decodeFlexibleStringIfPresent(forKey: .brands)
        nutriments = (try? container.decode(OpenFoodFactsNutriments.self, forKey: .nutriments)) ?? OpenFoodFactsNutriments()
        servingQuantity = try container.decodeFlexibleStringIfPresent(forKey: .servingQuantity)
        servingSize = try container.decodeFlexibleStringIfPresent(forKey: .servingSize)
    }
}

private struct ParsedServingOption {
    let title: String
    let quantity: Double
    let unit: String
    let gramEquivalent: Double?

    init(title: String, quantity: Double, unit: String, gramEquivalent: Double?) {
        self.title = title
        self.quantity = quantity
        self.unit = unit
        self.gramEquivalent = gramEquivalent
    }

    init?(servingSize: String) {
        let cleaned = servingSize.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let leadingQuantity = Self.leadingQuantity(from: cleaned)
        let parsedQuantity = leadingQuantity?.value ?? 1
        let remainder = leadingQuantity?.remainder ?? cleaned
        let unitCandidate = Self.leadingUnit(from: remainder) ?? "Portion"
        let grams = Self.gramEquivalent(from: cleaned)

        if Self.isDirectWeightOrVolumeUnit(unitCandidate), grams != nil, Self.containsOnlyDirectAmount(cleaned) {
            title = "Portion"
            quantity = 1
            unit = "Portion"
            gramEquivalent = grams
        } else {
            title = Self.localizedUnitTitle(unitCandidate)
            quantity = parsedQuantity
            unit = unitCandidate
            gramEquivalent = Self.gramEquivalent(forDirectUnit: unitCandidate) ?? grams
        }
    }

    private static func localizedUnitTitle(_ unit: String) -> String {
        switch unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "serving", "portion":
            return "Portion"
        case "bar", "riegel":
            return "Riegel"
        case "slice", "slices", "scheibe", "scheiben":
            return "Scheibe"
        case "piece", "pieces", "stück", "stueck":
            return "Stück"
        case "unit", "units", "einheit", "einheiten":
            return "Einheit"
        case "bottle", "flasche":
            return "Flasche"
        case "can", "dose":
            return "Dose"
        case "cup", "becher":
            return "Becher"
        case "g", "kg", "mg", "ml", "l":
            return unit.lowercased()
        default:
            return unit.capitalized
        }
    }

    private static func leadingQuantity(from text: String) -> (value: Double, remainder: String)? {
        let pattern = #"^\s*([0-9]+(?:[\.,][0-9]+)?)\s*(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              match.numberOfRanges == 3,
              let valueRange = Range(match.range(at: 1), in: text),
              let remainderRange = Range(match.range(at: 2), in: text),
              let value = Double(text[valueRange].replacingOccurrences(of: ",", with: ".")) else {
            return nil
        }

        return (value, String(text[remainderRange]).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func leadingUnit(from text: String) -> String? {
        let delimiters = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "("))
        return text.components(separatedBy: delimiters)
            .first { !$0.isEmpty }?
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:"))
    }

    private static func containsOnlyDirectAmount(_ text: String) -> Bool {
        let pattern = #"^\s*[0-9]+(?:[\.,][0-9]+)?\s*(kg|g|mg|l|ml)\s*$"#
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func isDirectWeightOrVolumeUnit(_ unit: String) -> Bool {
        switch unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "kg", "g", "mg", "l", "ml":
            return true
        default:
            return false
        }
    }

    private static func gramEquivalent(from text: String) -> Double? {
        let pattern = #"([0-9]+(?:[\.,][0-9]+)?)\s*(kg|g|mg|l|ml)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: range)

        for match in matches.reversed() {
            guard match.numberOfRanges == 3,
                  let valueRange = Range(match.range(at: 1), in: text),
                  let unitRange = Range(match.range(at: 2), in: text),
                  let value = Double(text[valueRange].replacingOccurrences(of: ",", with: ".")) else {
                continue
            }

            switch text[unitRange].lowercased() {
            case "kg":
                return value * 1000
            case "g", "ml":
                return value
            case "mg":
                return value / 1000
            case "l":
                return value * 1000
            default:
                continue
            }
        }

        return nil
    }

    private static func gramEquivalent(forDirectUnit unit: String) -> Double? {
        switch unit.lowercased() {
        case "g", "ml":
            return 1
        case "kg", "l":
            return 1000
        case "mg":
            return 0.001
        default:
            return nil
        }
    }
}

private struct OpenFoodFactsNutriments: Decodable {
    let energyKcal100g: Double?
    let energyKcalServing: Double?
    let energyKj100g: Double?
    let energyKjServing: Double?
    let protein100g: Double?
    let proteinServing: Double?
    let fat100g: Double?
    let fatServing: Double?
    let carbohydrates100g: Double?
    let carbohydratesServing: Double?

    private static let kilojoulesPerKilocalorie = 4.184

    // Rund ein Viertel der Treffer fuehrt nur die Kilojoule-Angabe; ohne Umrechnung fielen sie
    // mangels Kalorien komplett aus der Suche.
    var caloriesPer100g: Double? {
        energyKcal100g ?? energyKj100g.map { $0 / Self.kilojoulesPerKilocalorie }
    }

    var caloriesPerServing: Double? {
        energyKcalServing ?? energyKjServing.map { $0 / Self.kilojoulesPerKilocalorie }
    }

    var nutritionPer100g: FoodNutrition {
        FoodNutrition(
            calories: caloriesPer100g,
            proteinGrams: protein100g,
            fatGrams: fat100g,
            carbohydrateGrams: carbohydrates100g
        )
    }

    var nutritionPerServing: FoodNutrition? {
        guard caloriesPerServing != nil || proteinServing != nil || fatServing != nil || carbohydratesServing != nil else {
            return nil
        }

        return FoodNutrition(
            calories: caloriesPerServing,
            proteinGrams: proteinServing,
            fatGrams: fatServing,
            carbohydrateGrams: carbohydratesServing
        )
    }

    init(
        energyKcal100g: Double? = nil,
        energyKcalServing: Double? = nil,
        energyKj100g: Double? = nil,
        energyKjServing: Double? = nil,
        protein100g: Double? = nil,
        proteinServing: Double? = nil,
        fat100g: Double? = nil,
        fatServing: Double? = nil,
        carbohydrates100g: Double? = nil,
        carbohydratesServing: Double? = nil
    ) {
        self.energyKcal100g = energyKcal100g
        self.energyKcalServing = energyKcalServing
        self.energyKj100g = energyKj100g
        self.energyKjServing = energyKjServing
        self.protein100g = protein100g
        self.proteinServing = proteinServing
        self.fat100g = fat100g
        self.fatServing = fatServing
        self.carbohydrates100g = carbohydrates100g
        self.carbohydratesServing = carbohydratesServing
    }

    enum CodingKeys: String, CodingKey {
        case energyKcal100g = "energy-kcal_100g"
        case energyKcalServing = "energy-kcal_serving"
        case energyKj100g = "energy-kj_100g"
        case energyKjServing = "energy-kj_serving"
        case energy100g = "energy_100g"
        case energyServing = "energy_serving"
        case protein100g = "proteins_100g"
        case proteinServing = "proteins_serving"
        case fat100g = "fat_100g"
        case fatServing = "fat_serving"
        case carbohydrates100g = "carbohydrates_100g"
        case carbohydratesServing = "carbohydrates_serving"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        energyKcal100g = try container.decodeFlexibleDoubleIfPresent(forKey: .energyKcal100g)
        energyKcalServing = try container.decodeFlexibleDoubleIfPresent(forKey: .energyKcalServing)
        energyKj100g = try container.decodeFlexibleDoubleIfPresent(forKey: .energyKj100g)
            ?? container.decodeFlexibleDoubleIfPresent(forKey: .energy100g)
        energyKjServing = try container.decodeFlexibleDoubleIfPresent(forKey: .energyKjServing)
            ?? container.decodeFlexibleDoubleIfPresent(forKey: .energyServing)
        protein100g = try container.decodeFlexibleDoubleIfPresent(forKey: .protein100g)
        proteinServing = try container.decodeFlexibleDoubleIfPresent(forKey: .proteinServing)
        fat100g = try container.decodeFlexibleDoubleIfPresent(forKey: .fat100g)
        fatServing = try container.decodeFlexibleDoubleIfPresent(forKey: .fatServing)
        carbohydrates100g = try container.decodeFlexibleDoubleIfPresent(forKey: .carbohydrates100g)
        carbohydratesServing = try container.decodeFlexibleDoubleIfPresent(forKey: .carbohydratesServing)
    }
}

private extension Array where Element == FoodServingOption {
    func removingDuplicateServings() -> [FoodServingOption] {
        var ids = Set<String>()
        return filter { ids.insert($0.id).inserted }
    }
}

private extension KeyedDecodingContainer {
    func decodeFlexibleStringIfPresent(forKey key: Key) throws -> String? {
        guard contains(key), !(try decodeNil(forKey: key)) else {
            return nil
        }

        if let value = try? decode(String.self, forKey: key) {
            return value
        }

        if let value = try? decode(Double.self, forKey: key) {
            return value.formatted(.number.grouping(.never))
        }

        if let value = try? decode(Int.self, forKey: key) {
            return String(value)
        }

        return nil
    }

    func decodeFlexibleDoubleIfPresent(forKey key: Key) throws -> Double? {
        guard contains(key), !(try decodeNil(forKey: key)) else {
            return nil
        }

        if let value = try? decode(Double.self, forKey: key) {
            return value
        }

        if let value = try? decode(Int.self, forKey: key) {
            return Double(value)
        }

        if let value = try? decode(String.self, forKey: key) {
            let normalizedValue = value.replacingOccurrences(of: ",", with: ".")
            return Double(normalizedValue)
        }

        return nil
    }
}

private extension Optional where Wrapped == Double {
    var roundedInt: Int? {
        guard let value = self, value.isFinite, value > 0 else { return nil }
        return Int(value.rounded())
    }
}

private extension Double {
    var roundedForDisplay: Double {
        (self * 10).rounded() / 10
    }

    var formattedForServing: String {
        if rounded() == self {
            return String(format: "%.0f", self)
        }

        return String(format: "%.1f", self)
    }
}
