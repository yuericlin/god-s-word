// ModuleLoader.swift
// Caches open SwordModule instances so chapter rendering stays fast.

import Foundation
import SwordReader

public actor ModuleLoader {
    public static let shared = ModuleLoader()
    /// LRU, not clear-all: Compare + reader + Strong's source
    /// + commentary passes four modules, and evicting the lot
    /// re-read and re-parsed every file (review P2).
    private var cache = LRUCache<String, SwordModule>(capacity: 6)

    public func module(for installed: InstalledModule) throws -> SwordModule {
        if let hit = cache.value(forKey: installed.id) { return hit }
        guard let v11n = installed.info.versification else { throw LoaderError.unsupported }
        let format: SwordStorageFormat = installed.info.usesRawStorage ? .raw
            : installed.info.usesV4Storage ? .zVerse4 : .zVerse
        let mod = try SwordModule(moduleDir: installed.moduleDir, versification: v11n,
                                  format: format)
        cache.set(mod, forKey: installed.id)
        return mod
    }

    public func evict(_ moduleID: String) { cache.removeValue(forKey: moduleID) }
}

public enum LoaderError: Error {
    case unsupported
}
