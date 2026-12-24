import CommonCrypto
import CryptoKit
import Foundation
import Security

/// A Chromium-family browser sign-ins can be imported from (spec 2026-11-24-browser-column-design.md §3).
public struct ChromeSource: Equatable, Sendable, Identifiable {
  public struct Profile: Equatable, Sendable, Identifiable {
    /// The profile's folder name ("Default", "Profile 1").
    public let id: String
    public let name: String
  }

  public enum Availability: Equatable, Sendable {
    case missing
    /// The browser is there, but macOS doesn't let this app read its data.
    case blocked
    case ready([Profile])
  }

  public enum KeyFailure: Error, Equatable, Sendable { case denied, missing }

  public let id: String
  public let name: String
  /// Its data folder, under ~/Library/Application Support.
  public let folder: String
  /// Its key's Keychain item is "<keyName> Safe Storage", account "<keyName>".
  public let keyName: String

  public static let all = [
    ChromeSource(id: "chrome", name: "Google Chrome", folder: "Google/Chrome", keyName: "Chrome"),
    ChromeSource(id: "arc", name: "Arc", folder: "Arc/User Data", keyName: "Arc"),
    ChromeSource(id: "brave", name: "Brave", folder: "BraveSoftware/Brave-Browser", keyName: "Brave"),
    ChromeSource(id: "edge", name: "Microsoft Edge", folder: "Microsoft Edge", keyName: "Microsoft Edge"),
    ChromeSource(id: "comet", name: "Comet", folder: "Comet", keyName: "Comet"),
    ChromeSource(id: "chromium", name: "Chromium", folder: "Chromium", keyName: "Chromium"),
  ]

  public static var applicationSupport: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
  }

  public func root(in support: URL = applicationSupport) -> URL {
    support.appendingPathComponent(folder, isDirectory: true)
  }

  /// `Local State` decides: other apps leave folders for browsers that aren't installed.
  public func availability(in support: URL = applicationSupport) -> Availability {
    let file = root(in: support).appendingPathComponent("Local State")
    let descriptor = open(file.path, O_RDONLY)
    guard descriptor >= 0 else { return errno == EPERM || errno == EACCES ? .blocked : .missing }
    close(descriptor)
    guard let data = try? Data(contentsOf: file) else { return .blocked }
    return .ready(Self.profiles(localState: data))
  }

  /// `profile.info_cache` (folder → name), "Default" first; just "Default" when the file can't be understood.
  static func profiles(localState: Data) -> [Profile] {
    let json = (try? JSONSerialization.jsonObject(with: localState)) as? [String: Any]
    let cache = (json?["profile"] as? [String: Any])?["info_cache"] as? [String: Any] ?? [:]
    let found = cache.compactMap { id, value -> Profile? in
      // A folder name only: nothing that could lead out of the browser's own folder.
      guard !id.isEmpty, !id.contains("/"), id != "..", id != "." else { return nil }
      let name = (value as? [String: Any])?["name"] as? String ?? ""
      return Profile(id: id, name: name.isEmpty ? id : name)
    }.sorted { ($0.id == "Default" ? 0 : 1, $0.id) < ($1.id == "Default" ? 0 : 1, $1.id) }
    return found.isEmpty ? [Profile(id: "Default", name: "Default")] : found
  }

  /// The password the browser's cookies are encrypted under. Blocks while macOS asks the user, so never call it on the
  /// main thread. Not `KeychainStore`: that remembers the answer, and this one must neither stay in memory nor turn a
  /// Deny into a no for good.
  public func safeStoragePassword() -> Result<String, KeyFailure> {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: "\(keyName) Safe Storage",
                                kSecAttrAccount as String: keyName,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return .failure(.missing) }
    guard status == errSecSuccess, let data = result as? Data, let password = String(data: data, encoding: .utf8) else {
      return .failure(.denied)
    }
    return .success(password)
  }
}

/// Reads a Chromium profile's cookies: copies the database (the browser may be open), decrypts, maps to `HTTPCookie`.
public enum ChromeCookies {
  public enum Failure: Error, Equatable, Sendable { case blocked, noCookies, unreadable(String) }

  public struct Found: Sendable {
    public var cookies: [HTTPCookie] = []
    /// Rows that couldn't be decrypted or mapped, by site.
    public var unreadable: [String: Int] = [:]
    /// Cookies a site set inside another site's page: WebKit has no way to add one.
    public var partitioned = 0
    public var expired = 0

    public init() {}

    public var skipped: Int { unreadable.values.reduce(0, +) + partitioned }
    /// Cookies by site, most first.
    public var sites: [(host: String, count: Int)] {
      Dictionary(grouping: cookies) { ChromeCookies.site($0.domain) }.map { ($0.key, $0.value.count) }
        .sorted { ($1.count, $0.host) < ($0.count, $1.host) }
    }
  }

  static func site(_ host: String) -> String { host.hasPrefix(".") ? String(host.dropFirst()) : host }

  public static func read(profile: URL, password: String, now: Date = Date()) throws -> Found {
    let files = FileManager.default
    let candidates = [profile.appendingPathComponent("Cookies"), profile.appendingPathComponent("Network/Cookies")]
    guard let source = candidates.first(where: { files.fileExists(atPath: $0.path) }) else { throw Failure.noCookies }
    let folder = files.temporaryDirectory.appendingPathComponent("glance-import-\(UUID().uuidString)", isDirectory: true)
    try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: folder) }
    let copy = folder.appendingPathComponent("Cookies")
    do {
      try files.copyItem(at: source, to: copy)
      for suffix in ["-wal", "-journal"] where files.fileExists(atPath: source.path + suffix) {
        try files.copyItem(atPath: source.path + suffix, toPath: copy.path + suffix)
      }
    } catch let error as CocoaError where error.code == .fileReadNoPermission {
      throw Failure.blocked
    }
    do {
      return try read(database: SQLiteDatabase(url: copy, name: "cookie copy"), key: key(password), now: now)
    } catch let failure as SQLiteFailure {
      throw Failure.unreadable(failure.description)
    }
  }

  private static func read(database: SQLiteDatabase, key: Data, now: Date) throws -> Found {
    var version = 0
    try database.query("SELECT value FROM meta WHERE key = 'version'", []) { version = $0.int(0) ?? 0 }
    var columns: Set<String> = []
    try database.query("SELECT name FROM pragma_table_info('cookies')", []) { row in
      if let name = row.text(0) { columns.insert(name) }
    }
    let partition = columns.contains("top_frame_site_key") ? "top_frame_site_key" : "''"
    var found = Found()
    try database.query("""
      SELECT host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, samesite, is_persistent,
             \(partition) FROM cookies
      """, []) { row in
      let host = row.text(0) ?? ""
      guard (row.text(10) ?? "").isEmpty else { found.partitioned += 1; return }
      // Microseconds since 1601-01-01.
      let expires = row.bool(9) ? Date(timeIntervalSince1970: row.double(5) / 1_000_000 - 11_644_473_600) : nil
      if let expires, expires <= now { found.expired += 1; return }
      let encrypted = row.blob(3)
      let value = encrypted.isEmpty ? row.text(2) : decrypt(encrypted, key: key, host: host, version: version)
      guard let value, let cookie = cookie(host: host, name: row.text(1) ?? "", value: value, path: row.text(4) ?? "/",
                                           expires: expires, secure: row.bool(6), httpOnly: row.bool(7),
                                           sameSite: row.int(8) ?? -1) else {
        found.unreadable[site(host), default: 0] += 1
        return
      }
      found.cookies.append(cookie)
    }
    return found
  }

  static func key(_ password: String) -> Data {
    let salt = Array("saltysalt".utf8)
    var key = [UInt8](repeating: 0, count: kCCKeySizeAES128)
    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count, salt, salt.count,
                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &key, key.count)
    return Data(key)
  }

  /// "v10" + AES-128-CBC; from database version 24 the text starts with the SHA-256 of the cookie's host. nil when any
  /// of that doesn't hold.
  static func decrypt(_ encrypted: Data, key: Data, host: String, version: Int) -> String? {
    guard encrypted.starts(with: Data("v10".utf8)),
          var plain = crypt(encrypted.dropFirst(3), key: key, operation: CCOperation(kCCDecrypt)) else { return nil }
    if version >= 24 {
      guard plain.starts(with: Data(SHA256.hash(data: Data(host.utf8)))) else { return nil }
      plain = Data(plain.dropFirst(SHA256.byteCount))
    }
    return String(data: plain, encoding: .utf8)
  }

  /// AES-128-CBC with PKCS#7 and Chromium's fixed IV (16 spaces). The tests encrypt their fixtures with it too.
  static func crypt(_ input: Data, key: Data, operation: CCOperation) -> Data? {
    let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)
    let bytes = [UInt8](input), key = [UInt8](key)
    var output = [UInt8](repeating: 0, count: bytes.count + kCCBlockSizeAES128)
    var count = 0
    let status = CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), key, key.count, iv,
                         bytes, bytes.count, &output, output.count, &count)
    return status == kCCSuccess ? Data(output.prefix(count)) : nil
  }

  /// A host with a leading "." is a domain cookie; without one it stays with that host only.
  static func cookie(host: String, name: String, value: String, path: String, expires: Date?, secure: Bool,
                     httpOnly: Bool, sameSite: Int) -> HTTPCookie? {
    guard !host.isEmpty else { return nil }
    var properties: [HTTPCookiePropertyKey: Any] = [.domain: host, .name: name, .value: value, .path: path]
    if let expires { properties[.expires] = expires } else { properties[.discard] = "TRUE" }
    if secure { properties[.secure] = "TRUE" }
    if httpOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
    switch sameSite {
    case 1: properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax
    case 2: properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict
    default: break
    }
    return HTTPCookie(properties: properties)
  }
}
