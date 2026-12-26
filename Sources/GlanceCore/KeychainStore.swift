import Foundation
import Security

/// One generic-password item in the login keychain.
///
/// macOS asks for the Mac password before an app it doesn't trust yet reads an item (a Glance signed with another
/// certificate is new to it), in a dialog that doesn't say what for. So a read is quiet unless the user just asked for
/// it: `needsPermission` then says that the item is there and `read(asking: true)` would get it.
///
/// The first answer is kept in memory for the rest of the process: the value, or that there is none. `save` and
/// `delete` keep that copy current; a change made outside Glance is seen after a relaunch.
public struct KeychainStore: Sendable {
  public let service: String
  public let account: String

  /// The ElevenLabs API key. `security add-generic-password -s dev.glance.Glance -a elevenlabs` writes the same item.
  public static let elevenLabs = KeychainStore(service: "dev.glance.Glance", account: "elevenlabs")

  /// A cloud voice provider's key. `provider(.elevenLabs)` is the same item as `elevenLabs`.
  public static func provider(_ id: ProviderID) -> KeychainStore {
    KeychainStore(service: "dev.glance.Glance", account: id.keychainAccount)
  }

  public init(service: String, account: String) {
    self.service = service
    self.account = account
  }

  private var query: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: service,
     kSecAttrAccount as String: account]
  }

  /// `asking` lets macOS show its password dialog: only from a button that says so.
  public func read(asking: Bool = false) -> String? {
    if let cached = Self.cache.entry(for: cacheKey), !(asking && cached.needsPermission) { return cached.value }
    let entry = keychainRead(asking: asking)
    Self.cache.set(entry, for: cacheKey)
    return entry.value
  }

  /// The item is there, but macOS would have to ask the user before this app may read it.
  public var needsPermission: Bool {
    _ = read()
    return Self.cache.entry(for: cacheKey)?.needsPermission ?? false
  }

  /// Whether the item is there, without its value: reading only an item's attributes never asks for the Keychain
  /// password, so a "has a key?" check can run at launch. Read the value only when it's about to be used.
  public func exists() -> Bool {
    if Self.cache.entry(for: cacheKey)?.value != nil { return true }
    var query = query
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
  }

  private func keychainRead(asking: Bool) -> Cache.Entry {
    var query = query
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = asking ? SecItemCopyMatching(query as CFDictionary, &result)
      : Self.quietly { SecItemCopyMatching(query as CFDictionary, &result) }
    let refused = [errSecAuthFailed, errSecInteractionNotAllowed, errSecUserCanceled].contains(status)
    return Cache.Entry(value: (result as? Data).flatMap { String(data: $0, encoding: .utf8) }, needsPermission: refused)
  }

  /// Runs `body` with the Keychain's dialogs off, which fails it instead. The switch is the whole process's, and
  /// deprecated with the rest of the login keychain's API; the query's own keys don't stop that keychain's dialog.
  private static func quietly(_ body: () -> OSStatus) -> OSStatus {
    quiet.lock()
    defer { quiet.unlock() }
    var before = DarwinBoolean(true)
    SecKeychainGetUserInteractionAllowed(&before)
    SecKeychainSetUserInteractionAllowed(false)
    defer { SecKeychainSetUserInteractionAllowed(before.boolValue) }
    return body()
  }

  private static let quiet = NSLock()

  /// Replaces the stored value, creating the item the first time.
  @discardableResult
  public func save(_ value: String) -> Bool {
    // An update leaves the item to the app that made it, and unreadable here.
    if needsPermission { SecItemDelete(query as CFDictionary) }
    let data = Data(value.utf8)
    let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    let saved: Bool
    if status == errSecItemNotFound {
      var add = query
      add[kSecValueData as String] = data
      saved = SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    } else {
      saved = status == errSecSuccess
    }
    if saved { Self.cache.set(.init(value: value), for: cacheKey) }
    return saved
  }

  /// True when the item is gone afterwards, including when there was none.
  @discardableResult
  public func delete() -> Bool {
    let status = SecItemDelete(query as CFDictionary)
    let deleted = status == errSecSuccess || status == errSecItemNotFound
    if deleted { Self.cache.set(.init(value: nil), for: cacheKey) }
    return deleted
  }

  private var cacheKey: String { service + "\u{1F}" + account }
  private static let cache = Cache()

  /// What each item held when last read or written this run, shared by every `KeychainStore` for the same item.
  /// A missing entry means "not asked yet".
  private final class Cache: @unchecked Sendable {
    struct Entry {
      var value: String?
      var needsPermission = false
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func entry(for key: String) -> Entry? {
      lock.lock()
      defer { lock.unlock() }
      return entries[key]
    }

    func set(_ entry: Entry, for key: String) {
      lock.lock()
      entries[key] = entry
      lock.unlock()
    }
  }
}
