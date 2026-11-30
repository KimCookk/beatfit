import XCTest
@testable import Runner

/// Pure SessionTimeline / validatePlan tests (beat-rhythm design §11.2). No AVFoundation.
final class SessionTimelineTests: XCTestCase {
  private let s: UInt64 = 1_000_000_000            // 1 s in ns
  private let ms: UInt64 = 1_000_000               // 1 ms in ns
  private let start: UInt64 = 10_000_000_000       // arbitrary uptime anchor

  private func segment(token: UInt64 = 1, intervalMs: UInt64, beats: Int) -> Segment {
    let intervalNs = intervalMs * ms
    return Segment(token: token, startNs: start, intervalNs: intervalNs, beats: beats,
                   endNs: start + UInt64(beats) * intervalNs)
  }

  private func beatless(token: UInt64 = 1, lengthMs: UInt64) -> Segment {
    let len = lengthMs * ms
    return Segment(token: token, startNs: start, intervalNs: len, beats: 0,
                   endNs: start + len)
  }

  // MARK: TC-1 / TC-2 / TC-11 / spec §25 — durations and beat deadlines

  func testTC1_oneSecondOneTwoBeats() {
    XCTAssertEqual(SessionTimeline.phaseDurationMs(beatIntervalMs: 1000, beatCount: 1), 1000)
    XCTAssertEqual(SessionTimeline.phaseDurationMs(beatIntervalMs: 1000, beatCount: 2), 2000)
    XCTAssertEqual(SessionTimeline.beatDeadlines(startNs: start, intervalNs: s, beats: 1), [start])
    XCTAssertEqual(SessionTimeline.beatDeadlines(startNs: start, intervalNs: s, beats: 2),
                   [start, start + s])
  }

  func testTC2_halfSecondTwoThreeBeats() {
    XCTAssertEqual(SessionTimeline.phaseDurationMs(beatIntervalMs: 500, beatCount: 2), 1000)
    XCTAssertEqual(SessionTimeline.phaseDurationMs(beatIntervalMs: 500, beatCount: 3), 1500)
    XCTAssertEqual(SessionTimeline.beatDeadlines(startNs: start, intervalNs: 500 * ms, beats: 3),
                   [start, start + 500 * ms, start + 1000 * ms])
  }

  func testTC11_intervalChangeKeepsRatio() {
    XCTAssertEqual(SessionTimeline.phaseDurationMs(beatIntervalMs: 700, beatCount: 1), 700)
    XCTAssertEqual(SessionTimeline.phaseDurationMs(beatIntervalMs: 700, beatCount: 2), 1400)
  }

  func testSpec25_pointEightTimesThree() {
    XCTAssertEqual(SessionTimeline.phaseDurationMs(beatIntervalMs: 800, beatCount: 3), 2400)
    XCTAssertEqual(SessionTimeline.beatDeadlines(startNs: start, intervalNs: 800 * ms, beats: 3),
                   [start, start + 800 * ms, start + 1600 * ms])
    XCTAssertEqual(SessionTimeline.beatDeadlines(startNs: start, intervalNs: s, beats: 0), [])
  }

  // MARK: TC-3 / TC-4 / TC-5 / TC-7 — start sequence

  func testTC3_reminderOnCountdownFive() {
    XCTAssertEqual(
      SessionTimeline.startSequence(reminderPresent: true, countdownSeconds: 5,
                                    transitionMs: 1000, isPreview: false),
      [.reminder, .transition(.afterReminder, durationMs: 1000), .countdown(seconds: 5),
       .transition(.beforeWorkout, durationMs: 1000)])
  }

  func testTC4_reminderOffCountdownFive() {
    XCTAssertEqual(
      SessionTimeline.startSequence(reminderPresent: false, countdownSeconds: 5,
                                    transitionMs: 1000, isPreview: false),
      [.countdown(seconds: 5), .transition(.beforeWorkout, durationMs: 1000)])
  }

  func testTC5_reminderOnCountdownZero() {
    XCTAssertEqual(
      SessionTimeline.startSequence(reminderPresent: true, countdownSeconds: 0,
                                    transitionMs: 1000, isPreview: false),
      [.reminder, .transition(.beforeWorkout, durationMs: 1000)])
  }

  func testTC7_reminderOffCountdownZero() {
    XCTAssertEqual(
      SessionTimeline.startSequence(reminderPresent: false, countdownSeconds: 0,
                                    transitionMs: 1000, isPreview: false),
      [.transition(.beforeWorkout, durationMs: 1000)])
  }

  func testPreviewHasNoStartStages() {
    XCTAssertEqual(
      SessionTimeline.startSequence(reminderPresent: true, countdownSeconds: 5,
                                    transitionMs: 1000, isPreview: true), [])
  }

  // MARK: due()

  func testDueOnTimeBeat() {
    let seg = segment(intervalMs: 1000, beats: 3)
    let r = SessionTimeline.due(nowNs: start + s, segment: seg, currentToken: 1,
                                cursor: ClockCursor(lastBeatFired: 0, lastHeartbeatNs: start))
    XCTAssertEqual(r.event, .beat(1))
    XCTAssertEqual(r.cursor, ClockCursor(lastBeatFired: 1, lastHeartbeatNs: start))
    // Heartbeat (start + 1 s) is overdue too, so the next deadline is now.
    XCTAssertEqual(r.nextDeadlineNs, start + s)
  }

  func testDueEarlyNeverTraps() {
    let seg = segment(intervalMs: 1000, beats: 3)
    let cursor = ClockCursor(lastBeatFired: 0, lastHeartbeatNs: start)
    let r = SessionTimeline.due(nowNs: start - 5 * ms, segment: seg, currentToken: 1, cursor: cursor)
    XCTAssertEqual(r.event, .none)
    XCTAssertEqual(r.cursor, cursor)
    XCTAssertEqual(r.nextDeadlineNs, start + s)
    // now == 0 (before any start) is also safe.
    XCTAssertEqual(SessionTimeline.due(nowNs: 0, segment: seg, currentToken: 1, cursor: cursor).event,
                   .none)
  }

  func testDueOneBeatLate() {
    let seg = segment(intervalMs: 1000, beats: 3)
    let r = SessionTimeline.due(nowNs: start + s + 300 * ms, segment: seg, currentToken: 1,
                                cursor: ClockCursor(lastBeatFired: 0, lastHeartbeatNs: start + 500 * ms))
    XCTAssertEqual(r.event, .beat(1))
    XCTAssertEqual(r.cursor.lastBeatFired, 1)
    XCTAssertEqual(r.nextDeadlineNs, start + 1500 * ms)   // heartbeat before beat 2 at +2 s
  }

  func testDueMultiBeatStallDeliversSingleHighestBeat() {
    let seg = segment(intervalMs: 500, beats: 5)          // end = start + 2.5 s
    let r = SessionTimeline.due(nowNs: start + 1700 * ms, segment: seg, currentToken: 1,
                                cursor: ClockCursor(lastBeatFired: 0, lastHeartbeatNs: start + 1600 * ms))
    XCTAssertEqual(r.event, .beat(3))
    XCTAssertEqual(r.cursor.lastBeatFired, 3)
    XCTAssertEqual(r.nextDeadlineNs, start + 2000 * ms)
    let again = SessionTimeline.due(nowNs: start + 1700 * ms, segment: seg, currentToken: 1,
                                    cursor: r.cursor)
    XCTAssertEqual(again.event, .none)
  }

  func testDuePastEndDeliversEndEvenWithOverdueBeat() {
    let seg = segment(intervalMs: 1000, beats: 3)
    let cursor = ClockCursor(lastBeatFired: 0, lastHeartbeatNs: start)
    let r = SessionTimeline.due(nowNs: seg.endNs + 10 * ms, segment: seg, currentToken: 1, cursor: cursor)
    XCTAssertEqual(r, DueResult(event: .segmentEnd(scheduledEndNs: seg.endNs), cursor: cursor,
                                nextDeadlineNs: nil))
    // (d) exactly at end, too.
    XCTAssertEqual(
      SessionTimeline.due(nowNs: seg.endNs, segment: seg, currentToken: 1, cursor: cursor).event,
      .segmentEnd(scheduledEndNs: seg.endNs))
  }

  func testDueBeatlessSegmentNeverBeats() {
    let seg = beatless(lengthMs: 1000)                    // transition, intervalNs = 1e9
    let cursor = ClockCursor(lastBeatFired: 0, lastHeartbeatNs: start)
    let mid = SessionTimeline.due(nowNs: start + 500 * ms, segment: seg, currentToken: 1, cursor: cursor)
    XCTAssertEqual(mid.event, .none)
    XCTAssertEqual(mid.nextDeadlineNs, min(seg.endNs, start + s))
    for t in stride(from: start, to: seg.endNs, by: Int(100 * ms)) {
      let r = SessionTimeline.due(nowNs: t, segment: seg, currentToken: 1, cursor: cursor)
      if case .beat = r.event { XCTFail("beat on a beat-less segment at \(t)") }
    }
  }

  func testDueStaleTokenIsInert() {
    let seg = segment(token: 3, intervalMs: 1000, beats: 3)
    let cursor = ClockCursor(lastBeatFired: 0, lastHeartbeatNs: start)
    XCTAssertEqual(
      SessionTimeline.due(nowNs: start + 2 * s, segment: seg, currentToken: 4, cursor: cursor),
      DueResult(event: .none, cursor: cursor, nextDeadlineNs: nil))
  }

  // (a) no duplicate beat when the returned cursor is fed back.
  func testDueNoDuplicateBeat() {
    let seg = segment(intervalMs: 1000, beats: 3)
    let t = start + s + 20 * ms
    let r1 = SessionTimeline.due(nowNs: t, segment: seg, currentToken: 1,
                                 cursor: ClockCursor(lastBeatFired: 0, lastHeartbeatNs: start))
    XCTAssertEqual(r1.event, .beat(1))
    XCTAssertEqual(r1.cursor.lastBeatFired, 1)
    let r2 = SessionTimeline.due(nowNs: t, segment: seg, currentToken: 1, cursor: r1.cursor)
    XCTAssertNotEqual(r2.event, .beat(1))
    XCTAssertTrue(r2.event == .none || r2.event == .heartbeat)
  }

  // (b) beat-less heartbeat.
  func testDueBeatlessHeartbeat() {
    let seg = beatless(lengthMs: 3500)                    // reminder-cap-like
    let t = start + 1200 * ms
    let r = SessionTimeline.due(nowNs: t, segment: seg, currentToken: 1,
                                cursor: ClockCursor(lastBeatFired: 0, lastHeartbeatNs: start))
    XCTAssertEqual(r.event, .heartbeat)
    XCTAssertEqual(r.cursor.lastHeartbeatNs, t)
    XCTAssertEqual(r.nextDeadlineNs, min(seg.endNs, t + 1_000_000_000))
  }

  // (c) precedence at a shared deadline: beat, then heartbeat, then none.
  func testDuePrecedenceAtSharedDeadline() {
    let seg = segment(intervalMs: 500, beats: 4)          // end = start + 2 s
    let now = start + s
    let r1 = SessionTimeline.due(nowNs: now, segment: seg, currentToken: 1,
                                 cursor: ClockCursor(lastBeatFired: 1, lastHeartbeatNs: start))
    XCTAssertEqual(r1, DueResult(event: .beat(2), cursor: ClockCursor(lastBeatFired: 2, lastHeartbeatNs: start),
                                 nextDeadlineNs: start + s))
    let r2 = SessionTimeline.due(nowNs: now, segment: seg, currentToken: 1, cursor: r1.cursor)
    XCTAssertEqual(r2, DueResult(event: .heartbeat, cursor: ClockCursor(lastBeatFired: 2, lastHeartbeatNs: now),
                                 nextDeadlineNs: start + 1500 * ms))
    let r3 = SessionTimeline.due(nowNs: now, segment: seg, currentToken: 1, cursor: r2.cursor)
    XCTAssertEqual(r3.event, .none)
    XCTAssertEqual(r3.cursor, r2.cursor)
    XCTAssertEqual(r3.nextDeadlineNs, start + 1500 * ms)
  }

  // (e) a long stall yields one heartbeat, re-seeded at now.
  func testDueStallHeartbeatNoBurst() {
    let seg = beatless(lengthMs: 20_000)
    let last = start
    let now = last + 5 * s
    let r = SessionTimeline.due(nowNs: now, segment: seg, currentToken: 1,
                                cursor: ClockCursor(lastBeatFired: 0, lastHeartbeatNs: last))
    XCTAssertEqual(r.event, .heartbeat)
    XCTAssertEqual(r.cursor.lastHeartbeatNs, now)
    XCTAssertEqual(r.nextDeadlineNs, now + s)
    XCTAssertEqual(SessionTimeline.due(nowNs: now, segment: seg, currentToken: 1, cursor: r.cursor).event,
                   .none)
  }

  // MARK: deltaNs / nextAnchor / beatIndex

  func testDeltaNsSignedAndSaturating() {
    XCTAssertEqual(SessionTimeline.deltaNs(500, 1_000), -500)
    XCTAssertEqual(SessionTimeline.deltaNs(1_000, 500), 500)
    XCTAssertEqual(SessionTimeline.deltaNs(0, UInt64.max), -Int64.max)
    XCTAssertEqual(SessionTimeline.deltaNs(UInt64.max, 0), Int64.max)
  }

  func testNextAnchor() {
    XCTAssertEqual(SessionTimeline.nextAnchor(scheduledEndNs: 1_000, nowNs: 500),
                   Anchor(anchorNs: 1_000, reanchored: false))
    let end = start + 2 * s
    XCTAssertEqual(SessionTimeline.nextAnchor(scheduledEndNs: end, nowNs: end + 3 * ms),
                   Anchor(anchorNs: end, reanchored: false))
    XCTAssertEqual(SessionTimeline.nextAnchor(scheduledEndNs: end, nowNs: end + 250 * ms),
                   Anchor(anchorNs: end, reanchored: false))
    XCTAssertEqual(SessionTimeline.nextAnchor(scheduledEndNs: end, nowNs: end + 251 * ms),
                   Anchor(anchorNs: end + 251 * ms, reanchored: true))
  }

  func testBeatIndexZeroBasedAndClamped() {
    XCTAssertEqual(SessionTimeline.beatIndex(elapsedNs: 0, intervalNs: s, beats: 3), 0)
    XCTAssertEqual(SessionTimeline.beatIndex(elapsedNs: 999 * ms, intervalNs: s, beats: 3), 0)
    XCTAssertEqual(SessionTimeline.beatIndex(elapsedNs: s, intervalNs: s, beats: 3), 1)
    XCTAssertEqual(SessionTimeline.beatIndex(elapsedNs: 2_999 * ms, intervalNs: s, beats: 3), 2)
    XCTAssertEqual(SessionTimeline.beatIndex(elapsedNs: 10 * s, intervalNs: s, beats: 3), 2)
    XCTAssertEqual(SessionTimeline.beatIndex(elapsedNs: 500_000_000, intervalNs: 0, beats: 0), 0)
    XCTAssertEqual(SessionTimeline.beatIndex(elapsedNs: 500_000_000, intervalNs: 1_000_000_000, beats: 0), 0)
  }

  /// AC-4.6: anchoring each segment on the previous scheduled end never drifts.
  func testChainedAnchorsOverTwentyRepsDoNotDrift() {
    let intervalMs = 800
    let beats = [1, 2]
    var anchor = start
    for _ in 0..<20 {
      for b in beats {
        let endNs = anchor + UInt64(SessionTimeline.phaseDurationMs(beatIntervalMs: intervalMs, beatCount: b)) * ms
        // Handler runs a little late each time; lateness must not accumulate.
        let next = SessionTimeline.nextAnchor(scheduledEndNs: endNs, nowNs: endNs + 37 * ms)
        XCTAssertFalse(next.reanchored)
        anchor = next.anchorNs
      }
    }
    let repNs = UInt64(intervalMs * 3) * ms
    XCTAssertEqual(anchor, start + 20 * repNs)
  }

  // MARK: TC-9 validatePlan

  private func bicepPlan() -> [String: Any] {
    [
      "beatIntervalSeconds": NSNumber(value: 1.0),
      "countdownSeconds": NSNumber(value: 5),
      "transitionIntervalSeconds": NSNumber(value: 1.0),
      "breathingCueEnabled": true,
      "reminderEnabled": true,
      "reminderMessages": SessionTimelineTests.bicepMessages,
      "isPreview": false,
      "phases": [
        ["id": "active", "type": "active", "displayName": "팔 접기", "beatCount": NSNumber(value: 1),
         "breathingCue": "exhale", "metronomeTickSource": "tick_active", "completesRep": false],
        ["id": "return", "type": "returnMovement", "displayName": "팔 내리기",
         "beatCount": NSNumber(value: 2), "breathingCue": "inhale",
         "metronomeTickSource": "tick_return", "completesRep": true],
      ] as [[String: Any]],
    ]
  }

  private func plan(_ key: String, _ value: Any?) -> [String: Any] {
    var map = bicepPlan()
    map[key] = value
    return map
  }

  private func planWithFirstBeatCount(_ value: Any?) -> [String: Any] {
    var map = bicepPlan()
    var phases = map["phases"] as! [[String: Any]]
    phases[0]["beatCount"] = value
    map["phases"] = phases
    return map
  }

  private func rejection(_ map: [String: Any]) -> PlanRejection? {
    if case .failure(let r) = SessionTimeline.validatePlan(map) { return r }
    return nil
  }

  private func decoded(_ map: [String: Any]) -> DecodedPlan? {
    try? SessionTimeline.validatePlan(map).get()
  }

  func testTC9_acceptsBicepWireMap() {
    let expected = DecodedPlan(
      beatIntervalMs: 1000, countdownSeconds: 5, transitionMs: 1000,
      phases: [
        WorkoutPhase(id: "active", type: .active, displayName: "팔 접기", beatCount: 1,
                     breathingCue: .exhale, metronomeTickSource: "tick_active", completesRep: false),
        WorkoutPhase(id: "return", type: .returnMovement, displayName: "팔 내리기", beatCount: 2,
                     breathingCue: .inhale, metronomeTickSource: "tick_return", completesRep: true),
      ],
      breathingCueEnabled: true, reminderEnabled: true,
      reminderMessages: SessionTimelineTests.bicepMessages, isPreview: false)
    XCTAssertEqual(SessionTimeline.validatePlan(bicepPlan()), .success(expected))
  }

  func testTC9_rejectsBadInterval() {
    XCTAssertEqual(rejection(plan("beatIntervalSeconds", NSNumber(value: 0))), .invalid("beatIntervalSeconds"))
    XCTAssertEqual(rejection(plan("beatIntervalSeconds", NSNumber(value: -1))), .invalid("beatIntervalSeconds"))
    XCTAssertEqual(rejection(plan("beatIntervalSeconds", NSNumber(value: Double.nan))), .invalid("beatIntervalSeconds"))
    XCTAssertEqual(rejection(plan("beatIntervalSeconds", NSNumber(value: Double.infinity))), .invalid("beatIntervalSeconds"))
    XCTAssertEqual(rejection(plan("beatIntervalSeconds", nil)), .missing("beatIntervalSeconds"))
    XCTAssertEqual(rejection(plan("beatIntervalSeconds", true)), .invalid("beatIntervalSeconds"))
    XCTAssertEqual(rejection(plan("beatIntervalSeconds", "1.0")), .invalid("beatIntervalSeconds"))
  }

  func testTC9_rejectsBadBeatCount() {
    XCTAssertEqual(rejection(planWithFirstBeatCount(NSNumber(value: 0))), .invalid("beatCount"))
    XCTAssertEqual(rejection(planWithFirstBeatCount(nil)), .missing("beatCount"))
    XCTAssertEqual(rejection(planWithFirstBeatCount(NSNumber(value: 1.7))), .invalid("beatCount"))
    XCTAssertEqual(rejection(planWithFirstBeatCount(true)), .invalid("beatCount"))
  }

  func testTC9_rejectsBadCountdown() {
    XCTAssertEqual(rejection(plan("countdownSeconds", NSNumber(value: -1))), .invalid("countdownSeconds"))
    XCTAssertEqual(rejection(plan("countdownSeconds", NSNumber(value: 2.5))), .invalid("countdownSeconds"))
  }

  func testTC9_rejectsMissingOrEmptyPhases() {
    XCTAssertEqual(rejection(plan("phases", nil)), .missing("phases"))
    XCTAssertEqual(rejection(plan("phases", [[String: Any]]())), .missing("phases"))
  }

  func testTC9_rejectsBadTransition() {
    XCTAssertEqual(rejection(plan("transitionIntervalSeconds", NSNumber(value: 0))),
                   .invalid("transitionIntervalSeconds"))
    XCTAssertEqual(rejection(plan("transitionIntervalSeconds", NSNumber(value: Double.nan))),
                   .invalid("transitionIntervalSeconds"))
  }

  func testTC9_clampsAndDefaults() {
    XCTAssertEqual(decoded(plan("beatIntervalSeconds", NSNumber(value: 9.0)))?.beatIntervalMs, 5000)
    XCTAssertEqual(decoded(plan("beatIntervalSeconds", NSNumber(value: 0.1)))?.beatIntervalMs, 200)
    XCTAssertEqual(decoded(plan("beatIntervalSeconds", NSNumber(value: 0.7)))?.beatIntervalMs, 700)
    XCTAssertEqual(decoded(planWithFirstBeatCount(NSNumber(value: 40)))?.phases.first?.beatCount, 16)
    XCTAssertEqual(decoded(plan("countdownSeconds", NSNumber(value: 99)))?.countdownSeconds, 60)
    XCTAssertEqual(decoded(plan("countdownSeconds", nil))?.countdownSeconds, 0)
    XCTAssertEqual(decoded(plan("transitionIntervalSeconds", nil))?.transitionMs, 1000)
    XCTAssertEqual(decoded(plan("transitionIntervalSeconds", NSNumber(value: 10)))?.transitionMs, 3000)
    XCTAssertEqual(decoded(plan("breathingCueEnabled", nil))?.breathingCueEnabled, true)
    XCTAssertEqual(decoded(plan("reminderEnabled", nil))?.reminderEnabled, false)
    XCTAssertEqual(decoded(plan("reminderMessages", NSNull()))?.reminderMessages, [])
  }

  // MARK: validatePlan reminderMessages (exercise-reminders design §3, §9.2 #9)

  func testReminderMessagesMissingOrNullIsEmpty() {
    XCTAssertEqual(decoded(plan("reminderMessages", nil))?.reminderMessages, [])
    XCTAssertEqual(decoded(plan("reminderMessages", NSNull()))?.reminderMessages, [])
  }

  func testReminderMessagesRejectsWrongTypes() {
    XCTAssertEqual(rejection(plan("reminderMessages", "text")), .invalid("reminderMessages"))
    XCTAssertEqual(rejection(plan("reminderMessages", ["a", NSNumber(value: 1)] as [Any])),
                   .invalid("reminderMessages"))
  }

  func testReminderMessagesTrimsAndDropsBlanks() {
    XCTAssertEqual(decoded(plan("reminderMessages", ["  a ", " ", ""]))?.reminderMessages, ["a"])
  }

  func testReminderMessagesCountBound() {
    let eight = (1...8).map { "m\($0)" }
    XCTAssertEqual(decoded(plan("reminderMessages", eight))?.reminderMessages, eight)
    XCTAssertEqual(rejection(plan("reminderMessages", eight + ["m9"])), .invalid("reminderMessages"))
  }

  func testReminderMessagesLengthBound() {
    let ok = String(repeating: "가", count: 120)
    XCTAssertEqual(decoded(plan("reminderMessages", [ok]))?.reminderMessages, [ok])
    XCTAssertEqual(rejection(plan("reminderMessages", [ok + "가"])), .invalid("reminderMessages"))
  }

  func testReminderMessagesPreserveOrder() {
    let four = [
      "발바닥 전체로 바닥을 단단하게 누르고 서주세요.",
      "숨을 들이마시고 배 주변을 단단하게 만들어 몸통을 고정해주세요.",
      "내려갈 때 무릎은 발끝이 향하는 방향을 따라 움직여주세요.",
      "올라올 때 엉덩이를 먼저 들어 올리기보다 머리를 천장 쪽으로 올린다고 생각해주세요.",
    ]
    XCTAssertEqual(decoded(plan("reminderMessages", four))?.reminderMessages, four)
  }

  func testLegacyReminderVoiceTextIsIgnored() {
    var map = bicepPlan()
    map["reminderMessages"] = nil
    map["reminderVoiceText"] = "legacy"
    XCTAssertEqual(decoded(map)?.reminderMessages, [])
  }

  static let bicepMessages = [
    "몸통을 세우고 팔꿈치를 몸 옆에 편안하게 고정해주세요.",
    "손목은 꺾지 않고 팔꿈치가 앞뒤로 움직이지 않게 해주세요.",
    "손으로 무게를 들어 올리기보다 팔꿈치를 접어서 아래팔을 끌어올린다고 생각해주세요.",
  ]
}
final class FakeSpeechOutput: ReminderSpeechOutput {
  private(set) var enqueued: [String] = []
  private(set) var handles: [NSObject] = []
  private(set) var postDelays: [TimeInterval] = []
  private(set) var stopCount = 0
  func stopImmediately() { stopCount += 1 }
  func enqueue(_ text: String, postDelay: TimeInterval) -> AnyObject {
    let h = NSObject(); enqueued.append(text); handles.append(h); postDelays.append(postDelay); return h
  }
}

/// Pure ReminderSpeaker / reminder-callback guard / watchdog tests (exercise-reminders design
/// §9.2). No AVFoundation: the speech sink is a fake. Strings are neutral placeholders.
final class ReminderSpeakerTests: XCTestCase {
  private var output: FakeSpeechOutput!
  private var speaker: ReminderSpeaker!
  private var started: [Int] = []
  private var progressCount = 0
  private var finishedCount = 0

  override func setUp() {
    super.setUp()
    output = FakeSpeechOutput()
    speaker = ReminderSpeaker(output: output)
    started = []
    progressCount = 0
    finishedCount = 0
  }

  private func recording() -> ReminderCallbacks {
    ReminderCallbacks(
      cueStarted: { [unowned self] in self.started.append($0) },
      progressed: { [unowned self] in self.progressCount += 1 },
      finished: { [unowned self] in self.finishedCount += 1 })
  }

  // 1
  func testPlaysAllMessagesInOrderWithOneFlush() {
    speaker.play(["a", "b", "c"], callbacks: recording())
    XCTAssertEqual(output.enqueued, ["a", "b", "c"])
    XCTAssertEqual(output.stopCount, 1)
    XCTAssertTrue(speaker.isPlaying)
  }

  // 1b — gap between cues only; the last cue has none so its didFinish is not delayed.
  func testGapOnEveryCueExceptLast() {
    let gap = SessionTimeline.reminderCueGapSeconds
    XCTAssertGreaterThan(gap, 0)
    XCTAssertLessThan(gap * 1e9, Double(SessionTimeline.reminderStallTimeoutNs))
    speaker.play(["a", "b", "c"], callbacks: recording())
    XCTAssertEqual(output.postDelays, [gap, gap, 0])
  }

  func testSingleCueHasNoGap() {
    speaker.play(["a"], callbacks: recording())
    XCTAssertEqual(output.postDelays, [0])
  }

  // 2
  func testCompletesOnlyOnLastDidFinish() {
    speaker.play(["a", "b", "c"], callbacks: recording())
    let h = output.handles
    speaker.didStart(h[0])
    XCTAssertEqual(started, [0])
    speaker.didFinish(h[0])
    speaker.didFinish(h[1])
    XCTAssertEqual(finishedCount, 0)
    speaker.didStart(h[2])
    XCTAssertEqual(started, [0, 2])
    speaker.didFinish(h[2])
    XCTAssertEqual(finishedCount, 1)
    XCTAssertFalse(speaker.isPlaying)
    speaker.didFinish(h[2])
    speaker.didCancel(h[2])
    XCTAssertEqual(finishedCount, 1)
  }

  /// Harness: callbacks guarded by the production acceptance rule; `finished` advances to the
  /// stage after the reminder.
  private func advanceAfterReminder(countdownSeconds: Int) -> [StartStage] {
    let stages = SessionTimeline.startSequence(reminderPresent: true, countdownSeconds: countdownSeconds,
                                               transitionMs: 1000, isPreview: false)
    XCTAssertEqual(stages.first, .reminder)
    let ticket = StageTicket(generation: 1, segment: 1)
    let current = ticket
    let inReminder = true
    var advanced: [StartStage] = []
    speaker.play(["a", "b", "c"], callbacks: ReminderCallbacks(
      cueStarted: { _ in },
      progressed: {},
      finished: {
        guard SessionTimeline.acceptsReminderCallback(ticket, current: current,
                                                      inReminder: inReminder) else { return }
        advanced.append(stages[1])
      }))
    for h in output.handles { speaker.didFinish(h) }
    for h in output.handles { speaker.didFinish(h) }   // duplicates are ignored
    return advanced
  }

  // 3
  func testReminderCompletionAdvancesToTransition() {
    XCTAssertEqual(advanceAfterReminder(countdownSeconds: 5),
                   [.transition(.afterReminder, durationMs: 1000)])
    setUp()
    XCTAssertEqual(advanceAfterReminder(countdownSeconds: 0),
                   [.transition(.beforeWorkout, durationMs: 1000)])
  }

  // 4 (spec test case 35)
  func testStopDuringReminderIgnoresLateCompletion() {
    let ticket = StageTicket(generation: 5, segment: 9)
    var current = ticket
    var inReminder = true
    var advanced = 0
    speaker.play(["a", "b", "c"], callbacks: ReminderCallbacks(
      cueStarted: { _ in },
      progressed: {},
      finished: { [unowned self] in
        self.finishedCount += 1
        guard SessionTimeline.acceptsReminderCallback(ticket, current: current,
                                                      inReminder: inReminder) else { return }
        advanced += 1
      }))
    let h = output.handles
    speaker.didStart(h[0])
    speaker.stop()
    XCTAssertEqual(output.stopCount, 2)
    XCTAssertFalse(speaker.isPlaying)
    // The engine's stop bumps generation and segment and leaves the reminder state.
    current = StageTicket(generation: ticket.generation + 1, segment: ticket.segment + 1)
    inReminder = false
    speaker.didFinish(h[2])
    speaker.didCancel(h[0])
    XCTAssertEqual(finishedCount, 0)
    XCTAssertEqual(advanced, 0)
    XCTAssertFalse(SessionTimeline.acceptsReminderCallback(ticket, current: current,
                                                           inReminder: inReminder))
  }

  // 4a
  func testAcceptsReminderCallbackTruthTable() {
    let t = StageTicket(generation: 3, segment: 7)
    XCTAssertTrue(SessionTimeline.acceptsReminderCallback(t, current: t, inReminder: true))
    XCTAssertFalse(SessionTimeline.acceptsReminderCallback(
      t, current: StageTicket(generation: 4, segment: 7), inReminder: true))
    XCTAssertFalse(SessionTimeline.acceptsReminderCallback(
      t, current: StageTicket(generation: 3, segment: 8), inReminder: true))
    XCTAssertFalse(SessionTimeline.acceptsReminderCallback(t, current: t, inReminder: false))
  }

  // 5
  func testReplayAfterStopIgnoresPreviousPlay() {
    speaker.play(["a1", "a2"], callbacks: recording())
    let a = output.handles
    speaker.stop()
    speaker.play(["b1", "b2"], callbacks: recording())
    let b = Array(output.handles.suffix(2))
    speaker.didFinish(a[1])
    XCTAssertEqual(finishedCount, 0)
    speaker.didFinish(b[1])
    XCTAssertEqual(finishedCount, 1)
    speaker.didFinish(b[1])
    XCTAssertEqual(finishedCount, 1)
  }

  // 6
  func testSingleMessageCompletes() {
    speaker.play(["a"], callbacks: recording())
    speaker.didFinish(output.handles[0])
    XCTAssertEqual(finishedCount, 1)
  }

  // 7
  func testEmptyPlayIsNoOp() {
    speaker.play([], callbacks: recording())
    XCTAssertEqual(output.enqueued, [])
    XCTAssertFalse(speaker.isPlaying)
    XCTAssertEqual(started, [])
    XCTAssertEqual(progressCount, 0)
    XCTAssertEqual(finishedCount, 0)
  }

  func testProgressOnlyForTrackedUtterances() {
    speaker.play(["a", "b"], callbacks: recording())
    speaker.didProgress(output.handles[0])
    XCTAssertEqual(progressCount, 1)
    speaker.didProgress(NSObject())
    speaker.didStart(NSObject())
    XCTAssertEqual(progressCount, 1)
    XCTAssertEqual(started, [])
  }

  // 8
  func testWatchdogPureFunctionsAndMargins() {
    let last: UInt64 = 50_000_000_000
    let timeout = SessionTimeline.reminderStallTimeoutNs
    XCTAssertEqual(timeout, 30_000_000_000)
    XCTAssertFalse(SessionTimeline.reminderStalled(lastActivityNs: last, nowNs: last + timeout))
    XCTAssertTrue(SessionTimeline.reminderStalled(lastActivityNs: last, nowNs: last + timeout + 1))
    XCTAssertFalse(SessionTimeline.reminderStalled(lastActivityNs: last, nowNs: last - 1))
    XCTAssertFalse(SessionTimeline.reminderStalled(lastActivityNs: UInt64.max, nowNs: 0))
    XCTAssertEqual(SessionTimeline.reminderCeilingMs, 300_000)
    let msPerChar: UInt64 = 150   // measured ko-KR rate at 0.5 (design §5.3); test-local
    XCTAssertLessThan(
      UInt64(SessionTimeline.reminderMaxMessages * SessionTimeline.reminderMaxMessageChars) * msPerChar,
      UInt64(SessionTimeline.reminderCeilingMs) / 2)
    XCTAssertLessThan(UInt64(SessionTimeline.reminderMaxMessageChars) * msPerChar * 1_000_000,
                      SessionTimeline.reminderStallTimeoutNs)
  }
}

/// SessionTimeline.validatedSettings (persisted-settings contract). Legacy two-entry
/// phaseBeatCounts stay pairs natively; the Dart decoder (ExerciseSessionConfiguration.fromMap)
/// adds the prep default of 2.
final class SettingsValidationTests: XCTestCase {
  private func counts(_ out: [String: Any]) -> [String: [Int]] {
    out["phaseBeatCounts"] as? [String: [Int]] ?? [:]
  }

  func testEmptyInputFallsBackToDefaults() {
    let out = SessionTimeline.validatedSettings([:])
    XCTAssertEqual(out["exerciseId"] as? String, "")
    XCTAssertEqual(out["beatIntervalSeconds"] as? Double, 1.0)
    XCTAssertEqual(out["countdownSeconds"] as? Int, 5)
    XCTAssertEqual(out["reminderEnabled"] as? Bool, false)
    XCTAssertEqual(out["breathingCueEnabled"] as? Bool, true)
    XCTAssertTrue(counts(out).isEmpty)
  }

  func testUnknownKeysAreDropped() {
    let out = SessionTimeline.validatedSettings(
      ["firstPhaseDuration": 3, "secondPhaseDuration": 3, "legacyKey": true])
    XCTAssertEqual(Set(out.keys), ["exerciseId", "beatIntervalSeconds", "phaseBeatCounts",
                                   "countdownSeconds", "reminderEnabled", "breathingCueEnabled",
                                   "runningCadence"])
  }

  func testRunningCadenceDefaultsTo170() {
    XCTAssertEqual(SessionTimeline.validatedSettings([:])["runningCadence"] as? Int, 170)
  }

  func testRunningCadencePassesThroughAndClamps() {
    func cadence(_ raw: Any) -> Int? {
      SessionTimeline.validatedSettings(["runningCadence": raw])["runningCadence"] as? Int
    }
    XCTAssertEqual(cadence(175), 175)
    XCTAssertEqual(cadence(0), 100)
    XCTAssertEqual(cadence(999), 220)
    XCTAssertEqual(cadence(Double.nan), 170)
    XCTAssertEqual(cadence("x"), 170)
  }

  func testValidValuesPassThrough() {
    let out = SessionTimeline.validatedSettings([
      "exerciseId": "squat", "beatIntervalSeconds": 1.5, "countdownSeconds": 3,
      "reminderEnabled": true, "breathingCueEnabled": false,
      "phaseBeatCounts": ["squat": [2, 1, 3]],
    ])
    XCTAssertEqual(out["exerciseId"] as? String, "squat")
    XCTAssertEqual(out["beatIntervalSeconds"] as? Double, 1.5)
    XCTAssertEqual(out["countdownSeconds"] as? Int, 3)
    XCTAssertEqual(out["reminderEnabled"] as? Bool, true)
    XCTAssertEqual(out["breathingCueEnabled"] as? Bool, false)
    XCTAssertEqual(counts(out)["squat"], [2, 1, 3])
  }

  func testLegacyTwoEntryBeatCountsStayPairs() {
    let out = SessionTimeline.validatedSettings(["phaseBeatCounts": ["bicepCurl": [2, 3]]])
    XCTAssertEqual(counts(out)["bicepCurl"], [2, 3])
  }

  func testBadBeatCountShapesAreDropped() {
    let out = SessionTimeline.validatedSettings(["phaseBeatCounts": [
      "one": [1], "four": [1, 2, 3, 4], "notList": 3, "": [1, 2],
      String(repeating: "x", count: 65): [1, 2], "ok": [1, 2],
    ] as [String: Any]])
    XCTAssertEqual(Set(counts(out).keys), ["ok"])
  }

  func testOutOfRangeValuesClamp() {
    let out = SessionTimeline.validatedSettings([
      "beatIntervalSeconds": 0.1, "countdownSeconds": 99,
      "phaseBeatCounts": ["a": [0, 9, -4], "b": [3.6, 1.4]] as [String: Any],
    ])
    XCTAssertEqual(out["beatIntervalSeconds"] as? Double, 0.5)
    XCTAssertEqual(out["countdownSeconds"] as? Int, 15)
    XCTAssertEqual(counts(out)["a"], [1, 5, 1])
    XCTAssertEqual(counts(out)["b"], [4, 1])
    let hi = SessionTimeline.validatedSettings(["beatIntervalSeconds": 9, "countdownSeconds": -3])
    XCTAssertEqual(hi["beatIntervalSeconds"] as? Double, 2.0)
    XCTAssertEqual(hi["countdownSeconds"] as? Int, 0)
  }

  func testNonFiniteAndHugeValuesDoNotTrap() {
    let nan = SessionTimeline.validatedSettings(
      ["beatIntervalSeconds": Double.nan, "countdownSeconds": Double.infinity])
    XCTAssertEqual(nan["beatIntervalSeconds"] as? Double, 1.0)
    XCTAssertEqual(nan["countdownSeconds"] as? Int, 5)
    let huge = SessionTimeline.validatedSettings([
      "beatIntervalSeconds": 1e300, "countdownSeconds": 1e300,
      "phaseBeatCounts": ["a": [1e300, -1e300], "b": [Double.infinity, 2]] as [String: Any],
    ])
    XCTAssertEqual(huge["beatIntervalSeconds"] as? Double, 2.0)
    XCTAssertEqual(huge["countdownSeconds"] as? Int, 15)
    XCTAssertEqual(counts(huge)["a"], [5, 1])
    XCTAssertNil(counts(huge)["b"])
  }

  func testBoolIsNotANumber() {
    let out = SessionTimeline.validatedSettings([
      "beatIntervalSeconds": true, "countdownSeconds": true,
      "phaseBeatCounts": ["a": [true, 2], "b": [1, 2]] as [String: Any],
    ])
    XCTAssertEqual(out["beatIntervalSeconds"] as? Double, 1.0)
    XCTAssertEqual(out["countdownSeconds"] as? Int, 5)
    XCTAssertNil(counts(out)["a"])
    XCTAssertEqual(counts(out)["b"], [1, 2])
  }

  func testWrongTypedTogglesFallBackToDefaults() {
    let out = SessionTimeline.validatedSettings(
      ["reminderEnabled": 1, "breathingCueEnabled": "no", "exerciseId": 7])
    XCTAssertEqual(out["reminderEnabled"] as? Bool, false)
    XCTAssertEqual(out["breathingCueEnabled"] as? Bool, true)
    XCTAssertEqual(out["exerciseId"] as? String, "")
  }
}

/// Resume-at-beat-0 breathing cue decision (shared with phase entry).
final class BreathingCueDecisionTests: XCTestCase {
  func testFiresOnlyAtBeatZeroWhenEnabled() {
    for cue in [BreathingCue.inhale, .exhale] {
      XCTAssertTrue(SessionTimeline.breathingCueShouldFire(enabled: true, cue: cue, beatIndex: 0))
      XCTAssertFalse(SessionTimeline.breathingCueShouldFire(enabled: false, cue: cue, beatIndex: 0))
      XCTAssertFalse(SessionTimeline.breathingCueShouldFire(enabled: true, cue: cue, beatIndex: 1))
      XCTAssertFalse(SessionTimeline.breathingCueShouldFire(enabled: true, cue: cue, beatIndex: 3))
    }
  }

  func testHoldAndNoneNeverFire() {
    for cue in [BreathingCue.hold, .none] {
      XCTAssertFalse(SessionTimeline.breathingCueShouldFire(enabled: true, cue: cue, beatIndex: 0))
    }
  }
}

// MARK: - Shared vectors (test/vectors/engine_vectors.json)

/// Runs the cross-platform vector file shared with Kotlin JUnit and Dart. The file is read by a
/// path relative to this source file, so no Xcode resource change is needed. Vector-driven only.
/// The sinoKorean/ordinal groups are not consumed here: VoiceGuide is private to AppDelegate.swift
/// and iOS runtime code stays unchanged.
final class SharedVectorTests: XCTestCase {
  private struct Case {
    let name: String
    let input: [String: Any]
    let expected: Any
  }

  private static func loadVectors() throws -> [String: Any] {
    let url = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("test/vectors/engine_vectors.json")
    let data = try Data(contentsOf: url)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  private func cases(_ group: String) throws -> [Case] {
    let root = try SharedVectorTests.loadVectors()
    let list = try XCTUnwrap(root[group] as? [[String: Any]], "missing group \(group)")
    XCTAssertFalse(list.isEmpty, group)
    return list.map {
      Case(name: $0["name"] as! String, input: $0["input"] as? [String: Any] ?? [:],
           expected: $0["expected"] as Any)
    }
  }

  private func u64(_ v: Any?) -> UInt64 { (v as! NSNumber).uint64Value }
  private func int(_ v: Any?) -> Int { (v as! NSNumber).intValue }

  /// Round-trips through JSONSerialization so both sides carry the same representation.
  private func jsonified(_ value: Any) throws -> Any {
    let data = try JSONSerialization.data(withJSONObject: ["v": value])
    return try XCTUnwrap((JSONSerialization.jsonObject(with: data) as? [String: Any])?["v"])
  }

  private func assertSame(_ name: String, _ expected: Any, _ actual: Any, path: String = "$",
                          file: StaticString = #filePath, line: UInt = #line) {
    switch (expected, actual) {
    case let (e as [String: Any], a as [String: Any]):
      XCTAssertEqual(Set(e.keys), Set(a.keys), "\(name) \(path) keys", file: file, line: line)
      for (k, v) in e { if let av = a[k] { assertSame(name, v, av, path: "\(path).\(k)", file: file, line: line) } }
    case let (e as [Any], a as [Any]):
      XCTAssertEqual(e.count, a.count, "\(name) \(path) count", file: file, line: line)
      for (i, v) in e.enumerated() where i < a.count {
        assertSame(name, v, a[i], path: "\(path)[\(i)]", file: file, line: line)
      }
    case let (e as NSNumber, a as NSNumber):
      let eb = CFGetTypeID(e) == CFBooleanGetTypeID(), ab = CFGetTypeID(a) == CFBooleanGetTypeID()
      XCTAssertEqual(eb, ab, "\(name) \(path) bool-ness", file: file, line: line)
      XCTAssertEqual(e.doubleValue, a.doubleValue, accuracy: 1e-9, "\(name) \(path)", file: file, line: line)
    case let (e as String, a as String):
      XCTAssertEqual(e, a, "\(name) \(path)", file: file, line: line)
    case (is NSNull, is NSNull):
      break
    default:
      XCTFail("\(name) \(path): expected \(expected) but was \(actual)", file: file, line: line)
    }
  }

  func testStartSequence() throws {
    for c in try cases("startSequence") {
      let stages = SessionTimeline.startSequence(
        reminderPresent: c.input["reminderPresent"] as! Bool, countdownSeconds: int(c.input["countdownSeconds"]),
        transitionMs: int(c.input["transitionMs"]), isPreview: c.input["isPreview"] as! Bool)
      let actual: [[String: Any]] = stages.map {
        switch $0 {
        case .reminder: return ["kind": "reminder"]
        case .transition(let type, let ms):
          return ["kind": "transition", "type": type.rawValue, "durationMs": ms]
        case .countdown(let seconds): return ["kind": "countdown", "seconds": seconds]
        }
      }
      assertSame(c.name, c.expected, try jsonified(actual))
    }
  }

  func testPhaseDurationMs() throws {
    for c in try cases("phaseDurationMs") {
      XCTAssertEqual(SessionTimeline.phaseDurationMs(beatIntervalMs: int(c.input["beatIntervalMs"]),
                                                     beatCount: int(c.input["beatCount"])),
                     int(c.expected), c.name)
    }
  }

  func testBeatDeadlines() throws {
    for c in try cases("beatDeadlines") {
      let actual = SessionTimeline.beatDeadlines(startNs: u64(c.input["startNs"]),
                                                 intervalNs: u64(c.input["intervalNs"]),
                                                 beats: int(c.input["beats"]))
      assertSame(c.name, c.expected, try jsonified(actual))
    }
  }

  func testDue() throws {
    for c in try cases("due") {
      let s = c.input["segment"] as! [String: Any]
      let k = c.input["cursor"] as! [String: Any]
      let segment = Segment(token: u64(s["token"]), startNs: u64(s["startNs"]),
                            intervalNs: u64(s["intervalNs"]), beats: int(s["beats"]), endNs: u64(s["endNs"]))
      let r = SessionTimeline.due(nowNs: u64(c.input["nowNs"]), segment: segment,
                                  currentToken: u64(c.input["currentToken"]),
                                  cursor: ClockCursor(lastBeatFired: int(k["lastBeatFired"]),
                                                      lastHeartbeatNs: u64(k["lastHeartbeatNs"])))
      let event: [String: Any]
      switch r.event {
      case .none: event = ["kind": "none"]
      case .beat(let i): event = ["kind": "beat", "index": i]
      case .segmentEnd(let end): event = ["kind": "segmentEnd", "scheduledEndNs": end]
      case .heartbeat: event = ["kind": "heartbeat"]
      }
      let actual: [String: Any] = [
        "event": event,
        "cursor": ["lastBeatFired": r.cursor.lastBeatFired, "lastHeartbeatNs": r.cursor.lastHeartbeatNs],
        "nextDeadlineNs": r.nextDeadlineNs.map { $0 as Any } ?? NSNull(),
      ]
      assertSame(c.name, c.expected, try jsonified(actual))
    }
  }

  func testNextAnchor() throws {
    for c in try cases("nextAnchor") {
      let a = SessionTimeline.nextAnchor(scheduledEndNs: u64(c.input["scheduledEndNs"]),
                                         nowNs: u64(c.input["nowNs"]))
      assertSame(c.name, c.expected, try jsonified(["anchorNs": a.anchorNs, "reanchored": a.reanchored]))
    }
  }

  func testBeatIndex() throws {
    for c in try cases("beatIndex") {
      XCTAssertEqual(SessionTimeline.beatIndex(elapsedNs: u64(c.input["elapsedNs"]),
                                               intervalNs: u64(c.input["intervalNs"]),
                                               beats: int(c.input["beats"])), int(c.expected), c.name)
    }
  }

  func testBreathingCueShouldFire() throws {
    for c in try cases("breathingCueShouldFire") {
      let cue = BreathingCue(rawValue: c.input["cue"] as! String)!
      XCTAssertEqual(SessionTimeline.breathingCueShouldFire(
        enabled: c.input["enabled"] as! Bool, cue: cue, beatIndex: int(c.input["beatIndex"])),
        c.expected as! Bool, c.name)
    }
  }

  func testAcceptsReminderCallback() throws {
    func ticket(_ v: Any?) -> StageTicket {
      let m = v as! [String: Any]
      return StageTicket(generation: u64(m["generation"]), segment: u64(m["segment"]))
    }
    for c in try cases("acceptsReminderCallback") {
      XCTAssertEqual(SessionTimeline.acceptsReminderCallback(
        ticket(c.input["ticket"]), current: ticket(c.input["current"]),
        inReminder: c.input["inReminder"] as! Bool), c.expected as! Bool, c.name)
    }
  }

  func testReminderStalled() throws {
    for c in try cases("reminderStalled") {
      XCTAssertEqual(SessionTimeline.reminderStalled(lastActivityNs: u64(c.input["lastActivityNs"]),
                                                     nowNs: u64(c.input["nowNs"])),
                     c.expected as! Bool, c.name)
    }
  }

  func testConstants() throws {
    let k = try XCTUnwrap(try SharedVectorTests.loadVectors()["constants"] as? [String: Any])
    XCTAssertEqual(SessionTimeline.heartbeatNs, u64(k["heartbeatNs"]))
    XCTAssertEqual(SessionTimeline.reanchorThresholdNs, u64(k["reanchorThresholdNs"]))
    XCTAssertEqual(SessionTimeline.reminderMaxMessages, int(k["reminderMaxMessages"]))
    XCTAssertEqual(SessionTimeline.reminderMaxMessageChars, int(k["reminderMaxMessageChars"]))
    XCTAssertEqual(SessionTimeline.reminderStallTimeoutNs, u64(k["reminderStallTimeoutNs"]))
    XCTAssertEqual(SessionTimeline.reminderCeilingMs, int(k["reminderCeilingMs"]))
    XCTAssertEqual(SessionTimeline.reminderCueGapSeconds, (k["reminderCueGapSeconds"] as! NSNumber).doubleValue)
  }

  func testValidatePlan() throws {
    for c in try cases("validatePlan") {
      let actual: [String: Any]
      switch SessionTimeline.validatePlan(c.input) {
      case .success(let p):
        actual = ["ok": [
          "beatIntervalMs": p.beatIntervalMs, "countdownSeconds": p.countdownSeconds,
          "transitionMs": p.transitionMs, "breathingCueEnabled": p.breathingCueEnabled,
          "reminderEnabled": p.reminderEnabled, "reminderMessages": p.reminderMessages,
          "isPreview": p.isPreview,
          "phases": p.phases.map { [
            "id": $0.id, "type": $0.type.rawValue, "displayName": $0.displayName, "beatCount": $0.beatCount,
            "breathingCue": $0.breathingCue.rawValue, "metronomeTickSource": $0.metronomeTickSource,
            "completesRep": $0.completesRep,
          ] as [String: Any] },
        ] as [String: Any]]
      case .failure(.missing(let k)): actual = ["rejected": "missing \(k)"]
      case .failure(.invalid(let k)): actual = ["rejected": "invalid \(k)"]
      }
      assertSame(c.name, c.expected, try jsonified(actual))
    }
  }

  func testValidatedSettings() throws {
    for c in try cases("validatedSettings") {
      assertSame(c.name, c.expected, try jsonified(SessionTimeline.validatedSettings(c.input)))
    }
  }
}
