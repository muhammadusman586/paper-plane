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
  private let service: String
  public init() { service = "paper-plane.v1" }
  init(service: String) { self.service = service }
  private func query(_ id: Data) throws -> [String: Any] {
    var flags: SecKeychainStatus = 0
    guard SecKeychainGetStatus(nil, &flags) == errSecSuccess, flags & kSecUnlockStateStatus != 0
    else {
      throw PaperError.storage
    }
    return [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: id.urlString,
      kSecUseDataProtectionKeychain as String: false,
      kSecAttrSynchronizable as String: false,
    ]
  }
  public func load(_ id: Data) throws -> Data? {
    var q = try query(id)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let value = item as? Data else { throw PaperError.storage }
    return value
  }
  public func save(_ value: Data, for id: Data) throws {
    let q = try query(id)
    let attrs: [String: Any] = [
      kSecValueData as String: value
    ]
    var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(q.merging(attrs) { _, new in new } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw PaperError.storage }
  }
  public func remove(_ id: Data) throws {
    let status = SecItemDelete(try query(id) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw PaperError.storage }
  }
}

public protocol Inbox: AnyObject {
  func expiry(friend: Data, direction: UInt8, id: Data, digest: Data) throws -> UInt64?
  func insert(friend: Data, direction: UInt8, id: Data, frame: Data, expires: UInt64) throws
}

public final class MemoryInbox: Inbox {
  public func expiry(friend: Data, direction: UInt8, id: Data, digest: Data) -> UInt64? {
    guard let entry = entries[friend + Data([direction]) + id], entry.digest == digest else {
      return nil
    }
    return entry.expires
  }
  private var entries = [Data: (frame: Data, digest: Data, expires: UInt64)]()
  public init() {}
  public func insert(friend: Data, direction: UInt8, id: Data, frame: Data, expires: UInt64) throws
  {
    let key = friend + Data([direction]) + id
    guard entries[key] == nil else { throw PaperError.duplicate }
    entries[key] = (frame, frame.hash256, expires)
  }
}
