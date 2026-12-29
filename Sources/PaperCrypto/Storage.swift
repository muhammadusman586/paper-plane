import Foundation
import Security

public protocol KeyStorage: AnyObject {
  func load(_ id: Data) throws -> Data?
  func save(_ value: Data, for id: Data) throws
  func remove(_ id: Data) throws
}

public final class MemoryKeys: KeyStorage {
  private var items = [Data: Data]()
  public init() {}
  public func load(_ id: Data) -> Data? { items[id] }
  public func save(_ value: Data, for id: Data) { items[id] = value }
  public func remove(_ id: Data) { items.removeValue(forKey: id) }
}

public final class KeychainKeys: KeyStorage {
  public init() {}
  private func query(_ id: Data) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "paper-plane.v1",
      kSecAttrAccount as String: id.urlString,
      kSecUseDataProtectionKeychain as String: true,
      kSecAttrSynchronizable as String: false,
    ]
  }
  public func load(_ id: Data) throws -> Data? {
    var q = query(id)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let value = item as? Data else { throw PaperError.storage }
    return value
  }
  public func save(_ value: Data, for id: Data) throws {
    let q = query(id)
    let attrs: [String: Any] = [
      kSecValueData as String: value,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(q.merging(attrs) { _, new in new } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw PaperError.storage }
  }
  public func remove(_ id: Data) throws {
    let status = SecItemDelete(query(id) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw PaperError.storage }
  }
}

public protocol Inbox: AnyObject {
  func contains(friend: Data, direction: UInt8, id: Data, frame: Data) throws -> Bool
  func insert(friend: Data, direction: UInt8, id: Data, frame: Data, expires: UInt64) throws
}

public final class MemoryInbox: Inbox {
  public func contains(friend: Data, direction: UInt8, id: Data, frame: Data) -> Bool {
    entries[friend + Data([direction]) + id]?.0 == frame
  }
  private var entries = [Data: (Data, UInt64)]()
  public init() {}
  public func insert(friend: Data, direction: UInt8, id: Data, frame: Data, expires: UInt64) throws
  {
    let key = friend + Data([direction]) + id
    guard entries[key] == nil else { throw PaperError.duplicate }
    entries[key] = (frame, expires)
  }
}
