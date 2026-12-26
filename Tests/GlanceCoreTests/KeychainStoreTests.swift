import Foundation
import Security
import Testing
@testable import GlanceCore

/// Uses a throwaway service name so the real Glance key is never touched.
@Suite struct KeychainStoreTests {
  let store = KeychainStore(service: "dev.glance.Glance.tests.\(UUID().uuidString)", account: "elevenlabs")

  @Test func roundTripsAndOverwrites() {
    defer { store.delete() }
    #expect(store.read() == nil)
    #expect(store.save("sk_first"))
    #expect(store.read() == "sk_first")
    #expect(store.save("sk_second"))
    #expect(store.read() == "sk_second")
  }

  @Test func deleteRemovesAndIsIdempotent() {
    #expect(store.save("sk_gone"))
    #expect(store.delete())
    #expect(store.read() == nil)
    #expect(store.delete())
  }

  @Test func elevenLabsItemUsesTheDocumentedNames() {
    #expect(KeychainStore.elevenLabs.service == "dev.glance.Glance")
    #expect(KeychainStore.elevenLabs.account == "elevenlabs")
  }

  /// Every Keychain read can raise a macOS access prompt, so a key is read once and then served from memory.
  @Test func readsAreServedFromMemoryAfterTheFirst() {
    defer { store.delete() }
    #expect(store.save("sk_cached"))
    #expect(store.read() == "sk_cached")
    // Remove the item behind the store's back: the cached value still answers, with no second Keychain read.
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: store.service, kSecAttrAccount as String: store.account]
    #expect(SecItemDelete(query as CFDictionary) == errSecSuccess)
    #expect(store.read() == "sk_cached")
    // Going through the store keeps the cache honest.
    #expect(store.delete())
    #expect(store.read() == nil)
  }

  /// A denied prompt or a missing item is remembered too, so focusing Settings never asks again in the same run.
  @Test func aMissingItemIsAlsoRememberedUntilSaved() {
    defer { store.delete() }
    #expect(store.read() == nil)
    // Added behind the store's back after a failed read: the store keeps answering "none" without asking again.
    var add: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                              kSecAttrService as String: store.service, kSecAttrAccount as String: store.account]
    add[kSecValueData as String] = Data("sk_outside".utf8)
    #expect(SecItemAdd(add as CFDictionary, nil) == errSecSuccess)
    #expect(store.read() == nil)
    #expect(store.save("sk_saved"))
    #expect(store.read() == "sk_saved")
  }

  /// An item no app may read without the user's OK, as after a change of certificate. No dialog may show here.
  @Test func anItemMacOSWouldAskAboutReadsQuietlyAsLocked() throws {
    defer { store.delete() }
    let add = Process()
    add.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    add.arguments = ["add-generic-password", "-s", store.service, "-a", store.account, "-w", "sk_other", "-T", ""]
    try add.run()
    add.waitUntilExit()
    #expect(add.terminationStatus == 0)
    #expect(store.exists())
    #expect(store.read() == nil)
    #expect(store.needsPermission)
    // Pasting the key again makes the item this app's own.
    #expect(store.save("sk_again"))
    #expect(!store.needsPermission)
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecReturnData as String: true,
                                kSecAttrService as String: store.service, kSecAttrAccount as String: store.account]
    var data: CFTypeRef?
    #expect(SecItemCopyMatching(query as CFDictionary, &data) == errSecSuccess)
    #expect((data as? Data) == Data("sk_again".utf8))
  }

  @Test func aMissingItemNeedsNoPermission() {
    #expect(!store.needsPermission)
  }

  @Test func providerItemsShareTheServiceAndUseTheProviderAccount() {
    #expect(KeychainStore.provider(.elevenLabs).service == KeychainStore.elevenLabs.service)
    #expect(KeychainStore.provider(.elevenLabs).account == KeychainStore.elevenLabs.account)
    #expect(KeychainStore.provider(.miniMax).service == "dev.glance.Glance")
    #expect(KeychainStore.provider(.miniMax).account == "minimax")
  }
}
