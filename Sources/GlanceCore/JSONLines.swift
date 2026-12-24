import Foundation

/// Splits bytes read from a pipe into lines. A line longer than 1 MB is dropped, so a client that never sends a
/// newline can't grow the buffer forever.
public struct JSONLines {
  private var pending = Data()
  private var discarding = false
  private static let limit = 1 << 20

  public init() {}

  public mutating func append(_ data: Data) -> [String] {
    var lines: [String] = []
    for byte in data {
      if byte == UInt8(ascii: "\n") {
        if !discarding {
          let line = String(decoding: pending, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
          if !line.isEmpty { lines.append(line) }
        }
        pending.removeAll(keepingCapacity: true)
        discarding = false
      } else if !discarding {
        pending.append(byte)
        if pending.count > Self.limit {
          pending.removeAll()
          discarding = true
        }
      }
    }
    return lines
  }
}
