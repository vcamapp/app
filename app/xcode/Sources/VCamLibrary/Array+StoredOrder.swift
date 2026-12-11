extension Array {
    /// Sorts by the order the user arranged and the library remembers (`order` holds the elements' `id`).
    /// Elements that are not in it go together to the front when `unlistedFirst`, otherwise to the back,
    /// sorted among themselves with `areInIncreasingOrder`
    public func sorted(
        byStoredOrder order: [String],
        id: (Element) -> String,
        unlistedFirst: Bool,
        then areInIncreasingOrder: (Element, Element) -> Bool
    ) -> [Element] {
        let positions = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let unlisted = unlistedFirst ? -1 : order.count
        return sorted { lhs, rhs in
            let left = positions[id(lhs)] ?? unlisted
            let right = positions[id(rhs)] ?? unlisted
            guard left == right else { return left < right }
            return areInIncreasingOrder(lhs, rhs)
        }
    }
}
