import Foundation

nonisolated enum ShoppingNameCorrector {
    static func correct(_ name: String, using knownNames: [String]) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !knownNames.isEmpty else { return trimmed }

        let normalizedName = ShoppingCategoryDefaults.normalized(trimmed)
        guard !normalizedName.isEmpty else { return trimmed }

        var bestMatch: (name: String, distance: Int)?

        for candidate in knownNames {
            let normalizedCandidate = ShoppingCategoryDefaults.normalized(candidate)
            guard !normalizedCandidate.isEmpty else { continue }

            if normalizedCandidate == normalizedName {
                return candidate
            }

            let distance = editDistance(normalizedName, normalizedCandidate)
            guard distance <= allowedDistance(for: normalizedName, and: normalizedCandidate) else { continue }

            if bestMatch == nil || distance < bestMatch!.distance {
                bestMatch = (candidate, distance)
            }
        }

        return bestMatch?.name ?? trimmed
    }

    private static func allowedDistance(for lhs: String, and rhs: String) -> Int {
        let shortest = min(lhs.count, rhs.count)
        guard shortest >= 4 else { return 0 }
        return shortest <= 6 ? 1 : 2
    }

    private static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        guard !left.isEmpty else { return right.count }
        guard !right.isEmpty else { return left.count }

        var previousRow = Array(0...right.count)
        var currentRow = [Int](repeating: 0, count: right.count + 1)

        for leftIndex in 1...left.count {
            currentRow[0] = leftIndex
            for rightIndex in 1...right.count {
                let substitutionCost = left[leftIndex - 1] == right[rightIndex - 1] ? 0 : 1
                currentRow[rightIndex] = min(
                    previousRow[rightIndex] + 1,
                    currentRow[rightIndex - 1] + 1,
                    previousRow[rightIndex - 1] + substitutionCost
                )
            }
            previousRow = currentRow
        }

        return previousRow[right.count]
    }
}
