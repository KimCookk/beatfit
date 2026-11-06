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
                   endNs: start + UInt64(beats) * intervalNs, capOnly: false)
  }

  private func beatless(token: UInt64 = 1, lengthMs: UInt64) -> Segment {
    let len = lengthMs * ms
    return Segment(token: token, startNs: start, intervalNs: len, beats: 0,
                   endNs: start + len, capOnly: false)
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

  // MARK: Guidance (동작 안내) validation
  private func planWithGuidanceText(_ value: Any?) -> [String: Any] {
    var map = bicepPlan()
    var phases = map["phases"] as! [[String: Any]]
    phases[0]["guidanceText"] = value
    map["phases"] = phases
    return map
  }
  func testGuidanceAcceptedAndDecoded() {
    var map = bicepPlan()
    var phases = map["phases"] as! [[String: Any]]
    phases[0]["guidanceText"] = "팔 접기"
    phases[1]["guidanceText"] = "팔 내리기"
    map["phases"] = phases
    let plan = decoded(map)
    XCTAssertEqual(plan?.phases.map { $0.guidanceText }, ["팔 접기", "팔 내리기"])
    XCTAssertEqual(plan?.guidanceCueEnabled, true)
  }
  func testGuidanceTextRejectsNonString() {
    XCTAssertEqual(rejection(planWithGuidanceText(NSNumber(value: 5))), .invalid("guidanceText"))
  }
  func testGuidanceTextLengthBound() {
    let ok = String(repeating: "가", count: 24)
    XCTAssertEqual(decoded(planWithGuidanceText(ok))?.phases[0].guidanceText, ok)
    XCTAssertEqual(rejection(planWithGuidanceText(ok + "가")), .invalid("guidanceText"))
    XCTAssertEqual(decoded(planWithGuidanceText("  " + ok + "  "))?.phases[0].guidanceText, ok)
  }
  func testGuidanceTextMissingNullBlankIsNoCue() {
    XCTAssertEqual(decoded(bicepPlan())?.phases[0].guidanceText, "")
    XCTAssertEqual(decoded(planWithGuidanceText(NSNull()))?.phases[0].guidanceText, "")
    XCTAssertEqual(decoded(planWithGuidanceText("   "))?.phases[0].guidanceText, "")
  }
  func testGuidanceCueEnabledDefaultsTrueAndRejectsNonBool() {
    XCTAssertEqual(decoded(bicepPlan())?.guidanceCueEnabled, true)
    XCTAssertEqual(decoded(plan("guidanceCueEnabled", false))?.guidanceCueEnabled, false)
    XCTAssertEqual(rejection(plan("guidanceCueEnabled", "yes")), .invalid("guidanceCueEnabled"))
    XCTAssertEqual(rejection(plan("guidanceCueEnabled", NSNumber(value: 1))),
                   .invalid("guidanceCueEnabled"))
  }
  func testDecodeRoundTripWithGuidanceDisabled() {
    var map = plan("guidanceCueEnabled", false)
    var phases = map["phases"] as! [[String: Any]]
    phases[0]["guidanceText"] = "팔 접기"
    phases[1]["guidanceText"] = "팔 내리기"
    map["phases"] = phases
    let p = decoded(map)
    XCTAssertEqual(p?.guidanceCueEnabled, false)
    XCTAssertEqual(p?.phases.map { $0.guidanceText }, ["팔 접기", "팔 내리기"])
  }
  func testGuidanceStillValidTruthTable() {
    let t = StageTicket(generation: 3, segment: 7)
    func valid(_ ticket: StageTicket, phase: Bool = true, remaining: Int64) -> Bool {
      SessionTimeline.guidanceStillValid(ticket: ticket, current: t, isPhaseState: phase,
                                         remainingNs: remaining)
    }
    XCTAssertTrue(valid(t, remaining: 300_000_000))
    XCTAssertTrue(valid(t, remaining: 9_000_000_000))
    XCTAssertFalse(valid(t, remaining: 299_999_999))
    XCTAssertFalse(valid(t, remaining: -5))
    XCTAssertFalse(valid(t, phase: false, remaining: 9_000_000_000))
    XCTAssertFalse(valid(StageTicket(generation: 2, segment: 7), remaining: 9_000_000_000))
    XCTAssertFalse(valid(StageTicket(generation: 3, segment: 8), remaining: 9_000_000_000))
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

// MARK: - GuidanceSpeaker (phase-voice-cue design §3, §7)

final class FakeGuidanceOutput: SpeechOutput {
  private(set) var spoken: [(text: String, rate: Float)] = []
  private(set) var handles: [NSObject] = []
  private(set) var stopCount = 0
  var returnNil = false
  func stopImmediately() { stopCount += 1 }
  func enqueue(_ text: String, postDelay: TimeInterval) -> AnyObject {
    let h = NSObject(); handles.append(h); return h
  }
  func speakTracked(_ text: String, rate: Float) -> AnyObject? {
    if returnNil { return nil }
    let h = NSObject()
    spoken.append((text, rate)); handles.append(h)
    return h
  }
  var texts: [String] { spoken.map { $0.text } }
  var lastHandle: NSObject { handles.last! }
}

final class GuidanceSpeakerTests: XCTestCase {
  private var out: FakeGuidanceOutput!
  private var nowNs: UInt64 = 1_000_000_000
  private var speaker: GuidanceSpeaker!
  private let ticket = StageTicket(generation: 1, segment: 1)

  override func setUp() {
    out = FakeGuidanceOutput()
    nowNs = 1_000_000_000
    speaker = GuidanceSpeaker(output: out, now: { [unowned self] in self.nowNs })
  }

  private func cue(_ text: String, valid: @escaping () -> Bool = { true }) {
    speaker.cue(text, ticket: ticket, isStillValid: { _ in valid() })
  }

  func testIdleCueSpeaksOnceAtRepRate() {
    cue("A")
    XCTAssertEqual(out.texts, ["A"])
    XCTAssertEqual(out.spoken[0].rate, 0.5)
    XCTAssertEqual(out.stopCount, 0)
  }

  func testNilSpeakTrackedLeavesNothingTracked() {
    out.returnNil = true
    cue("A")
    out.returnNil = false
    // Nothing tracked: the next cue speaks immediately without interrupting anything.
    cue("B")
    XCTAssertEqual(out.texts, ["B"])
    XCTAssertEqual(out.stopCount, 0)
  }

  func testGuidanceInterruptsOlderGuidance() {
    cue("A")
    cue("B")
    XCTAssertEqual(out.texts, ["A", "B"])
    XCTAssertEqual(out.stopCount, 1)
  }

  func testRepCurrentQueuesCueAndPromotesWhenValid() {
    speaker.repStarted(NSObject())
    let rep = NSObject()
    speaker.repStarted(rep)
    cue("A")
    XCTAssertEqual(out.texts, [])
    XCTAssertEqual(out.stopCount, 0)
    speaker.didFinish(rep)
    XCTAssertEqual(out.texts, ["A"])
    speaker.didFinish(rep)
    XCTAssertEqual(out.texts, ["A"])
  }

  func testPendingDroppedWhenNoLongerValid() {
    let rep = NSObject()
    speaker.repStarted(rep)
    cue("A", valid: { false })
    speaker.didFinish(rep)
    XCTAssertEqual(out.texts, [])
  }

  func testNewerPendingReplacesOlder() {
    let rep = NSObject()
    speaker.repStarted(rep)
    cue("A")
    cue("B")
    speaker.didFinish(rep)
    XCTAssertEqual(out.texts, ["B"])
  }

  func testRepStartedClearsPendingAndReplacesGuidance() {
    cue("A")
    let rep = NSObject()
    speaker.repStarted(rep)
    cue("B")
    speaker.repStarted(NSObject())          // new rep clears the pending cue
    speaker.didFinish(rep)                  // old rep handle no longer current
    XCTAssertEqual(out.texts, ["A"])
    XCTAssertEqual(out.stopCount, 0)        // cue never interrupts a rep
  }

  func testPhaseBeganWithRepCurrentKeepsRepAndClearsPending() {
    let rep = NSObject()
    speaker.repStarted(rep)
    cue("A")
    speaker.phaseBegan()
    XCTAssertEqual(out.stopCount, 0)
    speaker.didFinish(rep)
    XCTAssertEqual(out.texts, [])
  }

  func testPhaseBeganStopsStaleGuidanceAndIdleIsNoOp() {
    speaker.phaseBegan()
    XCTAssertEqual(out.stopCount, 0)
    cue("A")
    speaker.phaseBegan()
    XCTAssertEqual(out.stopCount, 1)
    speaker.phaseBegan()
    XCTAssertEqual(out.stopCount, 1)
  }

  func testGuidanceOffNeverSpeaks() {
    // The engine calls only phaseBegan() when 동작 안내 is OFF or the text is blank.
    for _ in 0..<5 { speaker.phaseBegan() }
    XCTAssertEqual(out.texts, [])
  }

  func testResetClearsEverythingAndLateCallbacksAreIgnored() {
    let rep = NSObject()
    speaker.repStarted(rep)
    cue("A")
    speaker.reset()
    speaker.didFinish(rep)
    speaker.didCancel(rep)
    XCTAssertEqual(out.texts, [])
    cue("B")
    let b = out.lastHandle
    speaker.reset()
    speaker.didFinish(b)
    XCTAssertEqual(out.texts, ["B"])
    // After reset a new cue speaks immediately (no stale state).
    cue("C")
    XCTAssertEqual(out.texts, ["B", "C"])
    XCTAssertEqual(out.stopCount, 0)
  }

  func testForeignHandleIgnoredAndCancelBehavesLikeFinish() {
    let rep = NSObject()
    speaker.repStarted(rep)
    cue("A")
    speaker.didFinish(NSObject())
    XCTAssertEqual(out.texts, [])
    speaker.didCancel(rep)
    XCTAssertEqual(out.texts, ["A"])
  }

  func testLostRepCallbackIsClearedAfterThreeSeconds() {
    speaker.repStarted(NSObject())
    nowNs += 3_000_000_000
    cue("A")                                 // exactly 3 s: still pending
    XCTAssertEqual(out.texts, [])
    nowNs += 1
    cue("B")                                 // > 3 s: clear, flush, speak
    XCTAssertEqual(out.texts, ["B"])
    XCTAssertEqual(out.stopCount, 1)
  }

  func testLostRepCallbackDropsInvalidCue() {
    speaker.repStarted(NSObject())
    nowNs += 3_500_000_000
    cue("A", valid: { false })
    XCTAssertEqual(out.texts, [])
    XCTAssertEqual(out.stopCount, 1)
  }

  func testValidityIsOnlyCheckedOnPromotionOrLostCallbackPaths() {
    var calls = 0
    let check: (StageTicket) -> Bool = { _ in calls += 1; return true }
    speaker.cue("A", ticket: ticket, isStillValid: check)      // idle
    speaker.cue("B", ticket: ticket, isStillValid: check)      // interrupts guidance
    speaker.phaseBegan()
    XCTAssertEqual(calls, 0)
    let rep = NSObject()
    speaker.repStarted(rep)
    speaker.cue("C", ticket: ticket, isStillValid: check)      // pending
    XCTAssertEqual(calls, 0)
    speaker.didFinish(rep)                                      // promotion
    XCTAssertEqual(calls, 1)
  }

  func testReminderSpeakerIgnoresGuidanceHandles() {
    let reminder = ReminderSpeaker(output: out)
    var finished = 0
    reminder.play(["r1"], callbacks: ReminderCallbacks(
      cueStarted: { _ in }, progressed: {}, finished: { finished += 1 }))
    cue("A")
    let g = out.lastHandle
    reminder.didStart(g); reminder.didProgress(g); reminder.didFinish(g); reminder.didCancel(g)
    XCTAssertEqual(finished, 0)
    XCTAssertTrue(reminder.isPlaying)
  }
}

/// Engine code must stay exercise-agnostic: no exercise ids and no cue wording in AppDelegate.
final class GuidanceGuardTests: XCTestCase {
  private func appDelegateSource() throws -> String {
    let url = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Runner/AppDelegate.swift")
    return try String(contentsOf: url, encoding: .utf8)
  }

  func testEngineSourceHasNoExerciseIds() throws {
    let source = try appDelegateSource().lowercased()
    for id in ["chestPress", "latPulldown", "shoulderPress", "legPress", "legCurl",
               "bicepCurl", "squat"] {
      XCTAssertFalse(source.contains(id.lowercased()), id)
    }
  }

  func testEngineSourceHasNoCueText() throws {
    let source = try appDelegateSource()
    for cue in ["밀기", "돌아오기", "당기기", "밀어올리기", "내려오기", "다리 접기", "다리 펴기",
                "팔 접기", "팔 내리기", "준비", "내려가기", "올라오기"] {
      XCTAssertFalse(source.contains("\"\(cue)\""), cue)
    }
  }
}
