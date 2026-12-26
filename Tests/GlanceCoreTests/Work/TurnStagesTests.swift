import Foundation
import Testing
@testable import GlanceCore

@Suite struct TurnStagesTests {
  func run(_ id: String, _ kind: ToolKind, _ result: ToolResult?) -> TimelineRow {
    TimelineRow(id: "\(UUID())-\(id)", kind: .tool(name: "T", kind: kind, result: result, denied: false), time: nil, parent: nil)
  }
  func edit(_ path: String = "Sources/a.swift", running: Bool = false) -> TimelineRow {
    run("e", .edit(path: path, diff: []), running ? nil : ToolResult(output: "", isError: false))
  }
  func bash(_ command: String, _ output: String = "", exit: Int = 0, running: Bool = false) -> TimelineRow {
    run("b", .bash(command: command, summary: nil), running ? nil : ToolResult(output: output, isError: exit != 0, exitCode: exit))
  }
  func steps(_ rows: [TimelineRow], working: Bool = true, pr: BoardPR? = nil) -> [Peek.Step] { TurnStages.steps(rows, checks: [], working: working, pr: pr) }
  func states(_ rows: [TimelineRow], working: Bool = true) -> [Peek.Step.State] { steps(rows, working: working).map(\.state) }

  @Test func theMarksFollowOneTurnStepByStep() {
    var rows: [TimelineRow] = [run("r", .read(path: "a.swift"), ToolResult(output: "", isError: false))]
    #expect(steps(rows).isEmpty)
    #expect(states(rows + [edit(running: true)]) == [.now, .none, .none, .none])
    rows += [edit(), edit("Sources/b.swift")]
    #expect(steps(rows)[0] == Peek.Step("Code", "2 files", .done))
    #expect(states(rows + [bash("swift test", running: true)]) == [.done, .now, .none, .none])
    rows.append(bash("swift test 2>&1 | tail -5", "Test run with 14 tests failed after 1 second with 2 issues.\n2 failed, 12 passed", exit: 0))
    #expect(steps(rows)[1].state == .bad)
    // Red until it runs again, also while the fix is written.
    #expect(states(rows + [edit(running: true)]) == [.now, .bad, .none, .none] && states(rows + [edit()])[1] == .bad)
    rows += [edit(), bash("swift test")]
    #expect(states(rows) == [.done, .done, .none, .none])
    // What passed was the code before this change.
    #expect(states(rows + [edit()])[1] == .none)
    #expect(states(rows + [bash("gh pr create --fill", running: true)]) == [.done, .done, .now, .none])
    rows.append(bash("git push -u origin x && gh pr create --fill", "https://github.com/a/b/pull/482"))
    #expect(steps(rows)[2] == Peek.Step("PR", "#482", .done))
    rows.append(bash("gh pr merge 482 --merge"))
    #expect(states(rows) == [.done, .done, .done, .done])
  }

  @Test func neverGreenByGuess() {
    #expect(states([edit(), bash("npm test | tail -5", "done")]) == [.done, .none, .none, .none])
    #expect(states([edit(), bash("npm test | tail -5", "Tests: 3 passed, 3 total")])[1] == .done)
    #expect(steps([edit(), bash("npm test", "Tests: 2 failed, 3 passed", exit: 1)])[1] == Peek.Step("Test", "2 failed", .bad))
  }

  @Test func aTurnWithoutCodeHasNoMarks() {
    #expect(steps([edit("docs/plan.md"), edit("/Users/me/Desktop/report.html"), edit("/private/tmp/a.py"), bash("ls")]).isEmpty)
    #expect(steps([edit()], working: false).count == 4)
    // A tool that never got its answer isn't running once Claude has stopped.
    #expect(steps([edit(running: true)], working: false).isEmpty)
  }

  @Test func theSessionsPullRequestShowsUnlessItWasMergedBefore() {
    let open = BoardPR(number: 7, merged: false, checks: .passing), merged = BoardPR(number: 7, merged: true, checks: .passing)
    #expect(steps([edit()], pr: open)[2] == Peek.Step("PR", "#7", .done))
    #expect(steps([edit()], pr: merged)[2] == Peek.Step("PR", "", .none))
    #expect(steps([bash("gh pr merge 7")], pr: merged).map(\.state) == [.none, .none, .done, .done])
  }

  @Test(arguments: ["swift test --filter A", "npm test", "npm run test:unit -- -w", "cd web && pnpm test", "CI=1 npx vitest run", "yarn e2e", "python3 -m pytest -q", "cargo test",
                    "scripts/build.sh test", "./gradlew :app:testDebug", "go test ./...", "make test", "timeout 60 npm test", "claude plugin test ."])
  func aTestIsKnownByItsRunner(_ command: String) { #expect(TurnStages.stage(ofCommand: command) == .test) }

  @Test(arguments: ["ls tests", "git commit -m 'npm test'", "npm run build", "cat test.sh.log", "echo swift test", "gh pr view", "open latest.py"])
  func otherCommandsAreNot(_ command: String) { #expect(TurnStages.stage(ofCommand: command) == nil) }

  @Test func theLineSaysWhatHappens() {
    func words(_ kind: ToolKind, _ name: String = "T") -> String { TurnStages.words(kind, name: name) }
    #expect(words(.read(path: "a/refresh.ts")) == "Reading refresh.ts")
    #expect(words(.bash(command: "npm test", summary: "Run it")) == "Running the tests")
    #expect(words(.bash(command: "x", summary: "Build the app")) == "Building the app")
    #expect(words(.bash(command: "x", summary: "Run the server")) == "Running the server")
    #expect(words(.bash(command: "x", summary: "Make a voice")) == "Making a voice")
    #expect(words(.bash(command: "x", summary: "Baseline numbers")) == "Baseline numbers")
    #expect(words(.bash(command: "ls -l\npwd", summary: nil)) == "Running ls -l")
    #expect(words(.web("https://www.minimax.io/docs")) == "Reading minimax.io")
    #expect(words(.other(detail: ""), "mcp__minimax__text_to_audio") == "Text to audio")
  }
}
