// LRUCache.swift — small least-recently-used cache.
//
// Replaces count-capped dictionaries whose eviction was
// arbitrary (dictionary order) or all-at-once: when full,
// only the least recently used entry goes. Not thread-safe;
// callers serialize access (actor isolation or a lock).

public struct LRUCache<Key: Hashable, Value> {
    public let capacity: Int
    private var values: [Key: Value] = [:]
    /// Keys oldest-first; the last is most recently used.
    private var order: [Key] = []

    public init(capacity: Int) {
        precondition(capacity > 0, "LRUCache capacity must be positive")
        self.capacity = capacity
    }

    public var count: Int { values.count }

    public mutating func value(forKey key: Key) -> Value? {
        guard let hit = values[key] else { return nil }
        touch(key)
        return hit
    }

    public mutating func set(_ value: Value, forKey key: Key) {
        if values[key] != nil {
            values[key] = value
            touch(key)
            return
        }
        values[key] = value
        order.append(key)
        if order.count > capacity {
            let evicted = order.removeFirst()
            values.removeValue(forKey: evicted)
        }
    }

    public mutating func removeValue(forKey key: Key) {
        values.removeValue(forKey: key)
        order.removeAll { $0 == key }
    }

    private mutating func touch(_ key: Key) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}
