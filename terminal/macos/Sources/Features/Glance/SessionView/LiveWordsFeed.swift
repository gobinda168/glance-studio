import Combine
import Foundation
import GlanceCore

/// What Claude is writing in each session, as glance-replies posts it to `EventServer`.
@MainActor
final class LiveWordsFeed {
    static let shared = LiveWordsFeed()
    let words = PassthroughSubject<LiveWords, Never>()
    private var newest: [String: (words: LiveWords, at: Date)] = [:]

    func post(_ next: LiveWords) {
        if newest.count > 32, let oldest = newest.min(by: { $0.value.at < $1.value.at })?.key { newest[oldest] = nil }
        newest[next.session] = (next, Date())
        words.send(next)
    }

    func newest(in session: String) -> (words: LiveWords, at: Date)? { newest[session] }
}
