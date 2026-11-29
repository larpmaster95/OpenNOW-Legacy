import Foundation
extension NSLocking { func legacyWithLock<T>(_ body: () throws -> T) rethrows -> T { lock(); defer { unlock() }; return try body() } }
