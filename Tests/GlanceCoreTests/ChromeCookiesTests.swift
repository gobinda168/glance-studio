import CommonCrypto
import CryptoKit
import Foundation
import Testing
@testable import GlanceCore

/// A made-up profile: nothing here comes from a real browser.
private struct Fixture {
  let profile: URL
  let database: SQLiteDatabase
  let version: Int
  static let password = "not a real key"
  static let now = Date(timeIntervalSince1970: 1_800_000_000)

  init(version: Int = 24, partitions: Bool = true) throws {
    self.version = version
    profile = FileManager.default.temporaryDirectory.appendingPathComponent("chrome-cookies-\(UUID().uuidString)")
    database = try SQLiteDatabase(url: profile.appendingPathComponent("Cookies"), name: "fixture")
    try database.exec("""
      CREATE TABLE meta (key TEXT, value TEXT);
      INSERT INTO meta VALUES ('version', '\(version)');
      CREATE TABLE cookies (host_key TEXT, name TEXT, value TEXT, encrypted_value BLOB, path TEXT, expires_utc INTEGER,
        is_secure INTEGER, is_httponly INTEGER, samesite INTEGER, is_persistent INTEGER
        \(partitions ? ", top_frame_site_key TEXT DEFAULT ''" : ""));
      """)
  }

  func add(_ host: String, _ name: String, _ value: String, expiresIn: TimeInterval? = 3600, sameSite: Int = -1,
           raw: Data? = nil, partition: String? = nil) throws {
    let plain = (version >= 24 ? Data(SHA256.hash(data: Data(host.utf8))) : Data()) + Data(value.utf8)
    let encrypted = try raw ?? Data("v10".utf8)
      + #require(ChromeCookies.crypt(plain, key: ChromeCookies.key(Self.password), operation: CCOperation(kCCEncrypt)))
    let hex = encrypted.map { String(format: "%02x", $0) }.joined()
    let expires = expiresIn.map { Int((Self.now.timeIntervalSince1970 + $0 + 11_644_473_600) * 1_000_000) } ?? 0
    try database.exec("""
      INSERT INTO cookies (host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, samesite,
        is_persistent\(partition == nil ? "" : ", top_frame_site_key"))
      VALUES ('\(host)', '\(name)', '', X'\(hex)', '/', \(expires), 1, 1, \(sameSite), \(expiresIn == nil ? 0 : 1)
        \(partition.map { ", '\($0)'" } ?? ""));
      """)
  }

  func read(_ password: String = password) throws -> ChromeCookies.Found {
    try ChromeCookies.read(profile: profile, password: password, now: Self.now)
  }
}

@Test(arguments: [23, 24]) func chromeCookiesAreDecrypted(version: Int) throws {
  let fixture = try Fixture(version: version)
  try fixture.add(".example.com", "session", "héllo", sameSite: 1)
  let cookie = try #require(try fixture.read().cookies.first)
  #expect(cookie.name == "session")
  #expect(cookie.value == "héllo")
  #expect(cookie.domain == ".example.com")
  #expect(cookie.isSecure && cookie.isHTTPOnly)
  #expect(cookie.sameSitePolicy == .sameSiteLax)
  #expect(cookie.expiresDate == Fixture.now.addingTimeInterval(3600))
}

@Test func chromeHostOnlyAndSessionCookiesStayThatWay() throws {
  let fixture = try Fixture()
  try fixture.add("example.com", "a", "1", expiresIn: nil)
  let cookie = try #require(try fixture.read().cookies.first)
  #expect(cookie.domain == "example.com")
  #expect(cookie.isSessionOnly && cookie.expiresDate == nil)
}

@Test func chromeRowsThatCantComeOverAreCounted() throws {
  let fixture = try Fixture()
  try fixture.add("ok.com", "a", "1")
  try fixture.add("old.com", "a", "1", expiresIn: -1)
  try fixture.add("ok.com", "a", "framed", partition: "https://other.com")
  try fixture.add("new.com", "a", "1", raw: Data("v20whatever".utf8))
  let found = try fixture.read()
  #expect(found.cookies.map(\.value) == ["1"])
  #expect(found.expired == 1 && found.partitioned == 1 && found.skipped == 2)
  #expect(found.unreadable == ["new.com": 1])
  #expect(found.sites.map(\.host) == ["ok.com"])
}

@Test func chromesWrongKeyGivesNoCookies() throws {
  let fixture = try Fixture()
  for n in 0..<50 { try fixture.add("example.com", "c\(n)", "value \(n)") }
  let found = try fixture.read("another key")
  #expect(found.cookies.isEmpty && found.skipped == 50)
}

@Test func anotherHostsChromeCookieIsRefused() throws {
  let moved = Data(SHA256.hash(data: Data("evil.com".utf8))) + Data("x".utf8)
  let key = ChromeCookies.key("k")
  let encrypted = try Data("v10".utf8) + #require(ChromeCookies.crypt(moved, key: key, operation: CCOperation(kCCEncrypt)))
  #expect(ChromeCookies.decrypt(encrypted, key: key, host: "good.com", version: 24) == nil)
}

@Test func chromesOpenDatabaseIsReadWithItsLog() throws {
  let fixture = try Fixture()
  try fixture.database.query("PRAGMA journal_mode = WAL", []) { _ in }
  try fixture.add("example.com", "fresh", "1")
  #expect(FileManager.default.fileExists(atPath: fixture.profile.appendingPathComponent("Cookies-wal").path))
  #expect(try fixture.read().cookies.map(\.name) == ["fresh"])
}

@Test func anOlderChromeDatabaseStillImports() throws {
  let fixture = try Fixture(version: 20, partitions: false)
  try fixture.add("example.com", "a", "1")
  #expect(try fixture.read().cookies.count == 1)
}

@Test func chromeProfileWithoutCookiesSaysSo() {
  #expect(throws: ChromeCookies.Failure.noCookies) {
    try ChromeCookies.read(profile: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"), password: "x")
  }
}

@Test func chromeSourcesNeedTheirLocalState() throws {
  let support = FileManager.default.temporaryDirectory.appendingPathComponent("chrome-sources-\(UUID().uuidString)")
  let arc = try #require(ChromeSource.all.first { $0.id == "arc" })
  let root = arc.root(in: support)
  try FileManager.default.createDirectory(at: root.appendingPathComponent("NativeMessagingHosts"),
                                          withIntermediateDirectories: true)
  #expect(arc.availability(in: support) == .missing)
  let state = root.appendingPathComponent("Local State")
  try Data(#"{"profile":{"info_cache":{"Profile 1":{"name":"Work"},"Default":{"name":"Me"},"../x":{"name":"No"}}}}"#.utf8)
    .write(to: state)
  #expect(arc.availability(in: support) == .ready([.init(id: "Default", name: "Me"), .init(id: "Profile 1", name: "Work")]))
  try Data("{damaged".utf8).write(to: state)
  #expect(arc.availability(in: support) == .ready([.init(id: "Default", name: "Default")]))
  try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: state.path)
  #expect(arc.availability(in: support) == .blocked)
}
