import Foundation

package struct StorageBudget: Codable, Sendable {
  package var totalGB = 100
  package var projectGB = 50
  package var freePercent = 20
  package init() {}

  package func warning(_ items: [StorageItem], free: Double?, root: String? = nil) -> String? {
    if let free, free < Double(freePercent) { return "Under \(freePercent)% free" }
    if items.reduce(UInt64(0), { $0 + $1.bytes }) >= UInt64(totalGB) * 1_000_000_000 {
      return "Total ≥ \(totalGB) GB"
    }
    if StorageGroup.group(items).contains(where: {
      group in
      guard group.project != nil, group.bytes >= UInt64(projectGB) * 1_000_000_000 else {
        return false
      }
      guard let root else { return true }
      return group.project?.path == root || group.items.contains { $0.path == root + "/target" }
    }) {
      return "Project ≥ \(projectGB) GB"
    }
    return nil
  }
}

package struct CacheRule: Codable, Sendable {
  package let scopes: [CacheScope]
  package let days: Int
  package init(scopes: [CacheScope], days: Int) {
    self.scopes = scopes
    self.days = days
  }

  package func candidates(items: [StorageItem], protected: Set<String>?) -> [CacheScope] {
    guard let protected, !scopes.isEmpty else { return [] }
    let available = Set(items.compactMap(CacheScope.init))
    return scopes.filter { available.contains($0) && !protected.contains($0.root) }
  }
}
