import SwiftUI
import SwiftData

struct RecipeManagerView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CustomFoodRecipe.createdAt, order: .reverse) private var recipes: [CustomFoodRecipe]
    @Query(sort: \FoodIconRule.updatedAt, order: .reverse) private var foodIconRules: [FoodIconRule]

    var body: some View {
        List {
            if recipes.isEmpty {
                ContentUnavailableView(
                    "Keine Rezepte",
                    systemImage: "book.closed",
                    description: Text("Erstelle Rezepte, indem du mehrere Einträge im Ernährungsprotokoll auswählst und als Rezept speicherst.")
                )
            } else {
                ForEach(recipes) { recipe in
                    NavigationLink {
                        RecipeEditorView(recipe: recipe)
                    } label: {
                        HStack(spacing: 12) {
                            FoodIconView(icon: FoodIconResolver.icon(for: recipe.name, rules: foodIconRules))
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text(recipe.name)
                                    .font(.headline)
                                Text("\(recipe.calories) kcal pro \(recipe.unitName)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDelete(perform: deleteRecipes)
            }
        }
        .navigationTitle("Rezepte verwalten")
    }

    private func deleteRecipes(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(recipes[index])
        }
        try? modelContext.save()
    }
}

struct RecipeEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    
    let recipe: CustomFoodRecipe
    
    @Query(sort: \FoodLog.date, order: .reverse) private var logs: [FoodLog]
    @Query(sort: \FoodServingRule.updatedAt, order: .reverse) private var foodServingRules: [FoodServingRule]
    @Query(sort: \FoodIconRule.updatedAt, order: .reverse) private var foodIconRules: [FoodIconRule]

    @State private var name: String
    @State private var recipeUnit: String
    @State private var customRecipeUnit: String = ""
    @State private var calories: Int
    @State private var proteinGrams: Double?
    @State private var fatGrams: Double?
    @State private var carbohydrateGrams: Double?
    @State private var ingredientRows: [RecipeIngredientInput] = []

    init(recipe: CustomFoodRecipe) {
        self.recipe = recipe
        _name = State(initialValue: recipe.name)
        
        let unit = recipe.unitName
        let standardUnits = ["Portion", "Teller", "Stück", "g", "ml"]
        if standardUnits.contains(unit) {
            _recipeUnit = State(initialValue: unit)
            _customRecipeUnit = State(initialValue: "")
        } else {
            _recipeUnit = State(initialValue: "other")
            _customRecipeUnit = State(initialValue: unit)
        }
        
        _calories = State(initialValue: recipe.calories)
        _proteinGrams = State(initialValue: recipe.proteinGrams)
        _fatGrams = State(initialValue: recipe.fatGrams)
        _carbohydrateGrams = State(initialValue: recipe.carbohydrateGrams)
        _ingredientRows = State(initialValue: RecipeIngredientInput.rows(from: recipe.ingredients))
    }

    var body: some View {
        Form {
            Section("Rezept-Details") {
                TextField("Rezeptname", text: $name)
                
                Picker("Einheit", selection: $recipeUnit) {
                    Text("Portion").tag("Portion")
                    Text("Teller").tag("Teller")
                    Text("Stück").tag("Stück")
                    Text("g").tag("g")
                    Text("ml").tag("ml")
                    Text("Andere...").tag("other")
                }
                
                if recipeUnit == "other" {
                    TextField("Eigene Einheit eingeben", text: $customRecipeUnit)
                }
            }
            
            Section("Zutaten") {
                ForEach($ingredientRows) { $row in
                    RecipeEditorIngredientRow(
                        ingredient: $row,
                        allLogs: logs,
                        allRules: foodServingRules,
                        foodIconRules: foodIconRules,
                        onChange: updateRecipeTotals
                    )
                }
            }
            
            Section("Gesamtwerte (pro \(recipeUnit == "other" ? customRecipeUnit : recipeUnit))") {
                LabeledContent("Kalorien", value: "\(calories) kcal")
                LabeledContent("Protein", value: proteinGrams.map { String(format: "%.1f g", $0) } ?? "0.0 g")
                LabeledContent("Fett", value: fatGrams.map { String(format: "%.1f g", $0) } ?? "0.0 g")
                LabeledContent("Kohlenhydrate", value: carbohydrateGrams.map { String(format: "%.1f g", $0) } ?? "0.0 g")
            }
        }
        .navigationTitle("Rezept bearbeiten")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Speichern") {
                    save()
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func updateRecipeTotals() {
        let totalCalories = ingredientRows.reduce(0) { $0 + $1.scaledCalories }
        calories = totalCalories.roundedIntForInput
        proteinGrams = ingredientRows.sumOptional(\.scaledProteinGrams)
        fatGrams = ingredientRows.sumOptional(\.scaledFatGrams)
        carbohydrateGrams = ingredientRows.sumOptional(\.scaledCarbohydrateGrams)
    }

    private func save() {
        recipe.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        recipe.unitName = recipeUnit == "other" ? customRecipeUnit.trimmingCharacters(in: .whitespacesAndNewlines) : recipeUnit
        recipe.calories = calories
        recipe.proteinGrams = proteinGrams
        recipe.fatGrams = fatGrams
        recipe.carbohydrateGrams = carbohydrateGrams
        
        recipe.ingredients = ingredientRows.map { row in
            FoodRecipeIngredient(
                name: row.name,
                quantity: row.quantity ?? 0,
                unit: row.unit,
                calories: Int(row.scaledCalories),
                proteinGrams: row.scaledProteinGrams,
                fatGrams: row.scaledFatGrams,
                carbohydrateGrams: row.scaledCarbohydrateGrams
            )
        }
        
        try? modelContext.save()
        dismiss()
    }
}

struct RecipeEditorIngredientRow: View {
    @Binding var ingredient: RecipeIngredientInput
    let allLogs: [FoodLog]
    let allRules: [FoodServingRule]
    let foodIconRules: [FoodIconRule]
    let onChange: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                FoodIconView(icon: FoodIconResolver.icon(for: ingredient.name, rules: foodIconRules))
                
                Text(ingredient.name)
                    .font(.subheadline.weight(.semibold))
                
                Spacer()
                
                Text("\(ingredient.scaledCalories.roundedIntForInput) kcal")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            
            HStack(spacing: 12) {
                SelectAllDecimalField(
                    placeholder: "Menge",
                    value: $ingredient.quantity,
                    onValueChange: onChange
                )
                .frame(width: 80, height: 34)
                
                let options = servingOptionsForIngredient(name: ingredient.name)
                
                Picker("", selection: $ingredient.unit) {
                    ForEach(options) { option in
                        Text(option.displayTitle).tag(option.unit)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .onChange(of: ingredient.unit) { _, newUnit in
                    if let selectedOption = options.first(where: { $0.unit == newUnit }) {
                        changeIngredientUnit(row: &ingredient, newUnit: selectedOption, allServingOptions: options)
                        onChange()
                    }
                }
                
                Spacer()
            }
        }
        .padding(.vertical, 4)
    }

    private func servingOptionsForIngredient(name: String) -> [FoodServingOption] {
        var options: [FoodServingOption] = []
        
        // Find if we have a barcode in history logs for this food name
        var resolvedBarcode: String? = nil
        for log in allLogs {
            if log.name.localizedCaseInsensitiveCompare(name) == .orderedSame {
                if let barcode = log.barcode, !barcode.isEmpty {
                    resolvedBarcode = barcode
                    break
                }
            }
        }
        
        // 1. Custom portions from rules
        let nameKey = FoodIconRule.key(barcode: nil, name: name)
        let barcodeKey = resolvedBarcode.map { FoodIconRule.key(barcode: $0, name: name) }
        let customRules = allRules.filter { $0.key == nameKey || (barcodeKey != nil && $0.key == barcodeKey) }
        
        for rule in customRules {
            options.append(FoodServingOption(
                id: "custom-\(rule.id.uuidString)",
                title: rule.title,
                defaultQuantity: rule.defaultQuantity,
                unit: rule.unit,
                gramEquivalent: rule.gramEquivalent,
                nutritionPerUnit: nil
            ))
        }
        
        // 2. Match from logs
        for log in allLogs {
            if log.name.localizedCaseInsensitiveCompare(name) == .orderedSame {
                if let servingDesc = log.servingDescription {
                    let parsed = LoggedServingDescription(servingDesc)
                    
                    if let existingIndex = options.firstIndex(where: { $0.unit.localizedCaseInsensitiveCompare(parsed.unit) == .orderedSame }) {
                        // If we already have this unit but its gramEquivalent is nil, and the log has a non-nil one, replace it
                        if options[existingIndex].gramEquivalent == nil && parsed.gramEquivalent != nil {
                            options[existingIndex] = FoodServingOption(
                                id: "log-\(log.id.uuidString)",
                                title: parsed.unit,
                                defaultQuantity: parsed.quantity,
                                unit: parsed.unit,
                                gramEquivalent: parsed.gramEquivalent,
                                nutritionPerUnit: nil
                            )
                        }
                    } else {
                        options.append(FoodServingOption(
                            id: "log-\(log.id.uuidString)",
                            title: parsed.unit,
                            defaultQuantity: parsed.quantity,
                            unit: parsed.unit,
                            gramEquivalent: parsed.gramEquivalent,
                            nutritionPerUnit: nil
                        ))
                    }
                }
            }
        }
        
        // Determine which standard units are allowed
        let hasCustomOrLoggedUnits = options.contains { opt in
            let u = opt.unit.lowercased()
            return u != "g" && u != "ml" && u != "portion"
        }
        
        let showG = true
        let showMl = ingredient.unit.localizedCaseInsensitiveCompare("ml") == .orderedSame ||
                     options.contains { $0.unit.localizedCaseInsensitiveCompare("ml") == .orderedSame }
        
        let showPortion = ingredient.unit.localizedCaseInsensitiveCompare("Portion") == .orderedSame ||
                          options.contains { $0.unit.localizedCaseInsensitiveCompare("Portion") == .orderedSame } ||
                          !hasCustomOrLoggedUnits
        
        var finalOptions: [FoodServingOption] = []
        if showG {
            finalOptions.append(FoodServingOption(id: "g", title: "g", defaultQuantity: 100, unit: "g", gramEquivalent: 1, nutritionPerUnit: nil))
        }
        if showMl {
            finalOptions.append(FoodServingOption(id: "ml", title: "ml", defaultQuantity: 100, unit: "ml", gramEquivalent: 1, nutritionPerUnit: nil))
        }
        if showPortion {
            finalOptions.append(FoodServingOption(id: "portion", title: "Portion", defaultQuantity: 1, unit: "Portion", gramEquivalent: nil, nutritionPerUnit: nil))
        }
        
        // Append all custom/logged units (excluding standard ones we just filtered)
        for opt in options {
            let u = opt.unit.lowercased()
            if u != "g" && u != "ml" && u != "portion" {
                finalOptions.append(opt)
            }
        }
        
        // Ensure current unit is included
        if !finalOptions.contains(where: { $0.unit.localizedCaseInsensitiveCompare(ingredient.unit) == .orderedSame }) {
            finalOptions.append(FoodServingOption(
                id: "current",
                title: ingredient.unit,
                defaultQuantity: ingredient.baseQuantity,
                unit: ingredient.unit,
                gramEquivalent: nil,
                nutritionPerUnit: nil
            ))
        }
        
        return finalOptions
    }
 
    private func changeIngredientUnit(row: inout RecipeIngredientInput, newUnit: FoodServingOption, allServingOptions: [FoodServingOption]) {
        let oldOption = allServingOptions.first { $0.unit.localizedCaseInsensitiveCompare(row.unit) == .orderedSame }
        let oldGramEq = oldOption?.gramEquivalent ?? 1.0
        let newGramEq = newUnit.gramEquivalent ?? 1.0
        
        let oldQuantity = row.quantity ?? row.baseQuantity
        
        // Calculate the converted quantity in the new unit
        let convertedQuantity = (oldQuantity * oldGramEq) / newGramEq
        
        let oldBaseQty = row.baseQuantity
        let baseScaleFactor = (newUnit.defaultQuantity * newGramEq) / (oldBaseQty * oldGramEq)
        
        row.baseQuantity = newUnit.defaultQuantity
        row.quantity = convertedQuantity.roundedForInput
        row.unit = newUnit.unit
        row.calories = Int((Double(row.calories) * baseScaleFactor).rounded())
        row.proteinGrams = row.proteinGrams.map { $0 * baseScaleFactor }
        row.fatGrams = row.fatGrams.map { $0 * baseScaleFactor }
        row.carbohydrateGrams = row.carbohydrateGrams.map { $0 * baseScaleFactor }
    }
}

private extension Array where Element == RecipeIngredientInput {
    func sumOptional(_ keyPath: KeyPath<RecipeIngredientInput, Double?>) -> Double? {
        let values = compactMap { $0[keyPath: keyPath] }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +).roundedForInput
    }
}
