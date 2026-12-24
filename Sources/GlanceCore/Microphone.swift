/// A microphone this Mac can listen with.
public struct Microphone: Equatable, Sendable {
  public enum Link: Sendable { case usb, bluetooth, other }

  public let id: String
  public let name: String
  public let link: Link

  public init(id: String, name: String, link: Link) {
    (self.id, self.name, self.link) = (id, name, link)
  }

  /// The one to listen with: the one chosen in Settings while it's connected, else the Mac's own choice (`standard`). A USB one
  /// goes before earbuds: those switch to call quality to listen, and miss the first words while they do.
  public static func pick(from all: [Microphone], standard: String?, chosen: String?) -> Microphone? {
    if let mic = all.first(where: { $0.id == chosen }) { return mic }
    let own = all.first { $0.id == standard }
    return own?.link == .bluetooth ? all.first { $0.link == .usb } ?? own : own
  }
}
