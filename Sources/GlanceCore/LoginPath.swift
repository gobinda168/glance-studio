import Foundation

/// The login shell's `$PATH`, read from what the shell prints.
public enum LoginPath {
  /// Printed on both sides of `$PATH` by the login shell, so greetings and other noise can be ignored.
  public static let marker = "__GLANCE_PATH__"

  public static func parse(_ output: String) -> String? {
    let parts = output.components(separatedBy: marker)
    guard parts.count >= 3 else { return nil }
    let path = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
    return path.isEmpty ? nil : path
  }
}
