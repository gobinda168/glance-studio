import Foundation
import Testing
@testable import GlanceCore

struct CardQueueTests {
  let t0 = Date(timeIntervalSince1970: 1_000_000)
  func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

  /// Five arrivals in the wrong order.
  func full() -> CardQueue {
    var queue = CardQueue()
    queue.show("finished", level: .rest, now: t0)
    queue.show("sam", level: .wrote, now: t0)
    queue.show("prompt", level: .asks, now: t0)
    queue.show("nudge", level: .rest, waits: true, now: t0)
    queue.show("meeting", level: .now, now: t0)
    return queue
  }

  @Test func theOrder() {
    var queue = full()
    var seen: [String] = []
    while let id = queue.current?.id { seen.append(id); queue.drop(id, now: t0) }
    #expect(seen == ["meeting", "prompt", "sam", "finished", "nudge"])
  }

  @Test func moreGoesThroughAllOfThem() {
    var queue = full()
    var seen: [String] = []
    for _ in 0..<6 { seen.append(queue.current!.id); queue.next(now: t0) }
    #expect(seen == ["meeting", "prompt", "sam", "finished", "nudge", "meeting"])
    #expect(queue.waiting.count == 4)
  }

  @Test func whatIsBeingAnsweredStays() {
    var queue = CardQueue()
    queue.show("sam", level: .wrote, now: t0)
    queue.isBusy = true
    queue.show("prompt", level: .asks, now: t0)
    #expect(queue.current?.id == "sam" && queue.waiting.map(\.id) == ["prompt"])
    #expect(queue.tick(60, runs: true, now: at(60)) == nil)
    queue.clear(now: at(60))
    #expect(queue.current?.id == "sam")
    queue.drop("sam", now: at(61))
    #expect(queue.current?.id == "prompt" && !queue.isBusy)
  }

  @Test func timeRunsOnlyForTheOneBeingShown() {
    var queue = CardQueue()
    queue.show("sam", level: .wrote, now: t0)
    queue.show("finished", level: .rest, now: t0)
    #expect(queue.tick(19, runs: true, now: at(19)) == nil)
    #expect(queue.tick(5, runs: false, now: at(24)) == nil)
    #expect(queue.tick(1, runs: true, now: at(25)) == "sam")
    #expect(queue.current?.id == "finished")
    #expect(queue.tick(7, runs: true, now: at(32)) == nil && queue.tick(1, runs: true, now: at(33)) == "finished")
    #expect(queue.current == nil)
  }

  @Test func oneThatWaitedTenMinutesIsSkippedUnlessItAsks() {
    var queue = full()
    _ = queue.tick(1, runs: true, now: at(601))
    #expect(Set(queue.entries.map(\.id)) == ["meeting", "prompt", "nudge"])
    #expect(queue.current?.id == "meeting")
  }

  @Test func putAwayComesBackOnlyWhenAskedOrNew() {
    var queue = CardQueue()
    queue.show("prompt", level: .asks, now: t0)
    queue.putAway("prompt", now: t0)
    queue.show("prompt", level: .asks, fresh: false, now: t0) // the same dialog, read again
    #expect(queue.current == nil && queue.entries.count == 1)
    #expect(queue.recall(now: t0) && queue.current?.id == "prompt" && !queue.recall(now: t0))
    queue.putAway("prompt", now: t0)
    queue.show("prompt", level: .asks, now: t0) // the next question in that terminal
    #expect(queue.current?.id == "prompt")
    queue.show("quiet", level: .now, away: true, now: t0)
    #expect(queue.current?.id == "prompt")
  }

  @Test func clearLeavesWhatWaits() {
    var queue = full()
    #expect(queue.canClear)
    queue.clear(now: t0)
    #expect(queue.entries.map(\.id) == ["prompt", "nudge", "meeting"] && !queue.canClear)
  }

  @Test func aPressMeantForTheLastCardDoesNothing() {
    var queue = CardQueue()
    queue.show("a", level: .rest, now: t0)
    #expect(!queue.takesInput(now: at(0.4)) && queue.takesInput(now: at(0.5)))
    queue.show("a", level: .rest, fresh: false, now: at(1))
    #expect(queue.takesInput(now: at(1)))
    queue.show("a", level: .rest, now: at(2)) // new words in its place
    #expect(!queue.takesInput(now: at(2.1)))
    queue.show("b", level: .asks, now: at(5))
    #expect(!queue.takesInput(now: at(5.1)))
  }

  @Test func answeredElsewhereLeavesSoon() {
    var queue = CardQueue()
    queue.show("prompt", level: .asks, now: t0)
    queue.show("prompt", level: .rest, fresh: false, now: at(30))
    #expect(queue.tick(7, runs: true, now: at(37)) == nil && queue.tick(1, runs: true, now: at(38)) == "prompt")
  }
}
