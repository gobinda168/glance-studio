import Testing
@testable import GlanceKit

@Test func theCardGetsItsKeysBackWhenThePanelCloses() {
  var claims = CardKeyClaims(card: [.choice(0), .open])
  // Nothing to choose in the panel: the card still mustn't have them.
  claims.panel = []
  #expect(claims.owner == .panel && claims.wanted.isEmpty)
  // The card changes underneath.
  claims.card = [.allow, .deny]
  #expect(claims.wanted.isEmpty)
  claims.panel = nil
  #expect(claims.owner == .card && claims.wanted == [.allow, .deny])
}
