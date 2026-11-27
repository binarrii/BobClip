import BobClipCore
import Foundation

/// Fractional `Decimal` sort-key arithmetic and rebalancing utilities for ordered `LayoutItemModel` trees.
public enum FractionalSortKey: Sendable {
    public static let defaultStep: Decimal = 1
    public static let defaultStart: Decimal = 1

    /// Computes a fractional `Decimal` strictly between `lower` and `upper` when possible.
    /// - Parameters:
    ///   - lower: Preceding item's `sortKey`, or `nil` when inserting at the start.
    ///   - upper: Following item's `sortKey`, or `nil` when appending at the end.
    /// - Returns: A `Decimal` key ordered between the two bounds, or `nil` if the bounds are equal/inverted
    ///   or `Decimal` precision has been exhausted (indicating rebalancing is required).
    public static func insertionKey(between lower: Decimal?, and upper: Decimal?) -> Decimal? {
        switch (lower, upper) {
        case (nil, nil):
            return defaultStart
        case (nil, let u?):
            return u - defaultStep
        case (let l?, nil):
            return l + defaultStep
        case (let l?, let u?):
            guard l < u else { return nil }
            let mid = (l + u) / Decimal(2)
            guard mid > l && mid < u else {
                return nil
            }
            return mid
        }
    }

    /// Convenience helper returning a `Decimal` midpoint between `lower` and `upper`,
    /// falling back to `lower + 1` or `upper - 1` only when one bound is nil.
    /// Returns `nil` when a rebalance is required.
    public static func midpoint(between lower: Decimal?, and upper: Decimal?) -> Decimal? {
        insertionKey(between: lower, and: upper)
    }

    /// Returns `true` when inserting between `lower` and `upper` cannot produce a strictly distinct `Decimal`.
    public static func needsRebalance(between lower: Decimal?, and upper: Decimal?) -> Bool {
        insertionKey(between: lower, and: upper) == nil
    }

    /// Generates `count` evenly spaced ascending `Decimal` keys (`startingAt`, `startingAt + step`, ...).
    public static func generateKeys(
        count: Int,
        startingAt: Decimal = defaultStart,
        step: Decimal = defaultStep
    ) -> [Decimal] {
        guard count > 0 else { return [] }
        return (0..<count).map { index in
            startingAt + Decimal(index) * step
        }
    }

    /// Reassigns clean, evenly spaced `sortKey` values across `items` (preserving their current array order)
    /// and recursively across each item's `children`.
    public static func rebalance(
        _ items: [LayoutItemModel],
        startingAt: Decimal = defaultStart,
        step: Decimal = defaultStep
    ) -> [LayoutItemModel] {
        let keys = generateKeys(count: items.count, startingAt: startingAt, step: step)
        return zip(items, keys).map { item, key in
            var updated = item
            updated.sortKey = key
            if !updated.children.isEmpty {
                updated.children = rebalance(updated.children, startingAt: startingAt, step: step)
            }
            return updated
        }
    }

    /// Inserts `item` at `index` within `siblings`, assigning an appropriate fractional `sortKey`
    /// and automatically rebalancing `siblings` if fractional precision is exhausted.
    public static func inserting(
        _ item: LayoutItemModel,
        into siblings: [LayoutItemModel],
        at index: Int
    ) -> [LayoutItemModel] {
        let clampedIndex = max(0, min(index, siblings.count))
        let lower: Decimal? = clampedIndex > 0 ? siblings[clampedIndex - 1].sortKey : nil
        let upper: Decimal? = clampedIndex < siblings.count ? siblings[clampedIndex].sortKey : nil

        var newItem = item
        if let key = insertionKey(between: lower, and: upper) {
            newItem.sortKey = key
            var result = siblings
            result.insert(newItem, at: clampedIndex)
            return result
        }

        var result = siblings
        result.insert(newItem, at: clampedIndex)
        return rebalance(result)
    }
}
