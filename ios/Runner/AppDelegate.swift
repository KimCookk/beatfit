import Flutter
import UIKit
import AVFoundation
import MediaPlayer
import os.log

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let engine = WorkoutEngine()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RepBreath") else { return }
    let messenger = registrar.messenger()
    let channel = FlutterMethodChannel(name: "rep_breath/control", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterError(code: "engine", message: "Engine unavailable", details: nil)); return }
      do {
        switch call.method {
        case "loadSettings": result(self.engine.loadSettings())
        case "saveSettings":
          self.engine.saveSettings(call.arguments as? [String: Any] ?? [:]); result(nil)
        case "start":
          try self.engine.start(call.arguments as? [String: Any] ?? [:]); result(nil)
        case "pause": self.engine.pause(); result(nil)
        case "resume": try self.engine.resume(); result(nil)
        case "stop": self.engine.stop(); result(nil)
        case "requestSnapshot": self.engine.emitCurrentSnapshot(); result(nil)
        default: result(FlutterMethodNotImplemented)
        }
      } catch {
        self.engine.fail("운동 정보를 불러오지 못했어요. 다시 시작해주세요.")
        result(FlutterError(code: "engine", message: error.localizedDescription, details: nil))
      }
    }
    FlutterEventChannel(name: "rep_breath/events", binaryMessenger: messenger)
      .setStreamHandler(engine)
  }
}

// MARK: - Contract types (mirror design.md §1.1/§1.2/§1.3)

/// PhaseType wire names. The native engine NEVER branches on exercise id/name — only on these
/// generic, plan-supplied phase shapes (AC-NFR-2.1/3.1).
/// internal (module-visible) so RunnerTests can `@testable import Runner` (design §3.1.1).
enum PhaseType: String {
  case active
  case returnMovement
  case breathingPreparation
}

enum BreathingCue: String {
  case inhale
  case exhale
  case hold
  case none
}

/// SessionState wire names (lowercase .name convention, §1.1).
private enum SessionState: String {
  case idle
  case reminder
  case transition
  case countdown
  case breathingPreparation
  case firstPhase
  case secondPhase
  case repCompleted
  case paused
  case stopped
  case completed
  case error
  case unsupported
}

// MARK: - Beat-grid contract + pure timeline (beat-rhythm design §3.1.1, §4, §5.3, §6.2)
//
// Everything in this section is internal (module-visible) so RunnerTests can
// `@testable import Runner`. It is pure: no AVFoundation, no os_log, no clock reads.

enum TransitionType: String { case afterReminder, beforeWorkout }

struct WorkoutPhase: Equatable {
  let id: String
  let type: PhaseType
  let displayName: String
  let beatCount: Int
  let breathingCue: BreathingCue
  let metronomeTickSource: String
  let completesRep: Bool
  /// Spoken at phase start (동작 안내); "" = no cue. `var` + default so the memberwise init
  /// keeps it as an optional trailing parameter.
  var guidanceText: String = ""
}

struct DecodedPlan: Equatable {
  let beatIntervalMs: Int
  let countdownSeconds: Int
  let transitionMs: Int
  let phases: [WorkoutPhase]
  let breathingCueEnabled: Bool
  let reminderEnabled: Bool
  let reminderMessages: [String]           // ordered, trimmed, non-blank; [] = no reminder
  let isPreview: Bool
  var guidanceCueEnabled: Bool = true
}

/// Associated value = offending wire key, e.g. .invalid("beatIntervalSeconds").
enum PlanRejection: Error, Equatable { case missing(String), invalid(String) }

enum StartStage: Equatable {
  case reminder
  case transition(TransitionType, durationMs: Int)
  case countdown(seconds: Int)
}

/// All times are DispatchTime uptime nanoseconds.
/// Beat-less segments (transition, reminder watchdog): beats == 0 and intervalNs == endNs − startNs
/// (never 0: transitionMs ≥ 200 and reminder ceiling = 300 000 ms). Beat segments: intervalNs > 0.
struct Segment: Equatable {
  let token: UInt64                      // segmentToken at arm time (§4.2)
  let startNs: UInt64
  let intervalNs: UInt64
  let beats: Int
  let endNs: UInt64
  let capOnly: Bool
}

enum DueEvent: Equatable { case none, beat(Int), segmentEnd(scheduledEndNs: UInt64), heartbeat }

/// Per-segment clock bookkeeping. Owned by the clock queue (§4.2.1).
/// lastBeatFired: 0-based index of the last beat delivered (beat 0 is played by the engine at entry).
/// lastHeartbeatNs: uptime of the last heartbeat (or of armSegment).
struct ClockCursor: Equatable { var lastBeatFired: Int; var lastHeartbeatNs: UInt64 }

/// Result of one `due()` evaluation. `cursor` is the bookkeeping AFTER applying `event`;
/// `nextDeadlineNs` is computed from that updated cursor (nil = do not reschedule).
struct DueResult: Equatable { let event: DueEvent; let cursor: ClockCursor; let nextDeadlineNs: UInt64? }

/// Anchor decision for the segment that follows a scheduled end.
struct Anchor: Equatable { let anchorNs: UInt64; let reanchored: Bool }

enum SessionTimeline {
  static let heartbeatNs: UInt64 = 1_000_000_000
  static let reanchorThresholdNs: UInt64 = 250_000_000

  /// Start stages before phase 0 (spec §14–16). Mirrors test/support/session_timeline.dart.
  static func startSequence(reminderPresent: Bool, countdownSeconds: Int,
                            transitionMs: Int, isPreview: Bool) -> [StartStage] {
    if isPreview { return [] }                              // preview: phases only
    var s: [StartStage] = []
    if reminderPresent { s.append(.reminder) }              // ends on last utterance didFinish
    if countdownSeconds > 0 {
      if reminderPresent { s.append(.transition(.afterReminder, durationMs: transitionMs)) }
      s.append(.countdown(seconds: countdownSeconds))
    }
    s.append(.transition(.beforeWorkout, durationMs: transitionMs))
    return s                                                // then: phases[0]
  }

  /// Phase Duration = beatInterval × beatCount (spec §25), integer milliseconds.
  static func phaseDurationMs(beatIntervalMs: Int, beatCount: Int) -> Int {
    beatIntervalMs * beatCount
  }

  /// Absolute deadline of every beat k in 0..<beats: start + k·interval (additions only).
  static func beatDeadlines(startNs: UInt64, intervalNs: UInt64, beats: Int) -> [UInt64] {
    guard beats > 0 else { return [] }
    return (0..<beats).map { startNs + UInt64($0) * intervalNs }
  }

  /// Signed delta a − b in ns; never traps. EVERY subtraction of two clock times (UInt64)
  /// goes through this (§4.1). Saturating, so even |a − b| > Int64.max cannot trap.
  @inline(__always) static func deltaNs(_ a: UInt64, _ b: UInt64) -> Int64 {
    a >= b ? Int64(clamping: a - b) : -Int64(clamping: b - a)
  }

  /// Saturating clock-time addition (deadlines never wrap past UInt64.max).
  @inline(__always) private static func plus(_ a: UInt64, _ b: UInt64) -> UInt64 {
    let (v, overflow) = a.addingReportingOverflow(b)
    return overflow ? UInt64.max : v
  }

  /// min(nextBeatDeadline, endNs, lastHeartbeatNs + 1 s), evaluated on the given cursor (§4.2).
  static func nextDeadline(segment: Segment, cursor: ClockCursor) -> UInt64 {
    var next = min(segment.endNs, plus(cursor.lastHeartbeatNs, heartbeatNs))
    if segment.beats > 0, cursor.lastBeatFired + 1 < segment.beats {
      let (offset, overflow) = UInt64(cursor.lastBeatFired + 1)
        .multipliedReportingOverflow(by: segment.intervalNs)
      next = min(next, overflow ? UInt64.max : plus(segment.startNs, offset))
    }
    return next
  }

  /// Pure. The single event to deliver now, the cursor after applying it, and the next
  /// absolute deadline computed from that updated cursor (nil = stay idle).
  /// Precedence: stale token → early → end → beat → heartbeat → none (§4.2).
  static func due(nowNs: UInt64, segment: Segment, currentToken: UInt64,
                  cursor: ClockCursor) -> DueResult {
    // 1. stale
    guard segment.token == currentToken else {
      return DueResult(event: .none, cursor: cursor, nextDeadlineNs: nil)
    }
    // 2. early / out-of-order read
    let elapsed = deltaNs(nowNs, segment.startNs)
    if elapsed < 0 {
      return DueResult(event: .none, cursor: cursor,
                       nextDeadlineNs: nextDeadline(segment: segment, cursor: cursor))
    }
    // 3. end (wins over an overdue beat)
    if nowNs >= segment.endNs {
      return DueResult(event: .segmentEnd(scheduledEndNs: segment.endNs), cursor: cursor,
                       nextDeadlineNs: nil)
    }
    var updated = cursor
    // 4. beat — only for beat segments; the highest overdue index, intermediate ones skipped.
    if segment.beats > 0, segment.intervalNs > 0 {
      let floorIndex = UInt64(elapsed) / segment.intervalNs
      let k = Int(min(floorIndex, UInt64(segment.beats - 1)))
      if k > cursor.lastBeatFired {
        updated.lastBeatFired = k
        return DueResult(event: .beat(k), cursor: updated,
                         nextDeadlineNs: nextDeadline(segment: segment, cursor: updated))
      }
    }
    // 5. heartbeat — re-seeded at now, so a stall yields one heartbeat, not a burst.
    if nowNs >= plus(cursor.lastHeartbeatNs, heartbeatNs) {
      updated.lastHeartbeatNs = nowNs
      return DueResult(event: .heartbeat, cursor: updated,
                       nextDeadlineNs: nextDeadline(segment: segment, cursor: updated))
    }
    // 6. nothing due yet (fire within leeway)
    return DueResult(event: .none, cursor: cursor,
                     nextDeadlineNs: nextDeadline(segment: segment, cursor: cursor))
  }

  /// Anchor for the segment that follows `scheduledEndNs` (§4.3): the scheduled end when
  /// deltaNs(now, end) ≤ threshold (including now < end), else re-anchor at now.
  static func nextAnchor(scheduledEndNs: UInt64, nowNs: UInt64) -> Anchor {
    if deltaNs(nowNs, scheduledEndNs) <= Int64(reanchorThresholdNs) {
      return Anchor(anchorNs: scheduledEndNs, reanchored: false)
    }
    return Anchor(anchorNs: nowNs, reanchored: true)
  }

  /// 0-based beat index containing `elapsedNs`. 0 when beats == 0 or intervalNs == 0;
  /// otherwise min(Int(elapsedNs / intervalNs), beats − 1) (§5.3).
  static func beatIndex(elapsedNs: UInt64, intervalNs: UInt64, beats: Int) -> Int {
    guard beats > 0, intervalNs > 0 else { return 0 }
    return Int(min(elapsedNs / intervalNs, UInt64(beats - 1)))
  }

  // MARK: validatePlan (§6.2)

  /// Validates the INNER plan dictionary (the engine unwraps arguments["plan"]). Rejects the
  /// spec §34 invariant violations, clamps the outer defensive bounds. Pure: no logging here.
  static func validatePlan(_ map: [String: Any]) -> Result<DecodedPlan, PlanRejection> {
    do {
      guard let intervalSeconds = try number(map, "beatIntervalSeconds") else {
        throw PlanRejection.missing("beatIntervalSeconds")
      }
      guard intervalSeconds.isFinite, intervalSeconds > 0 else {
        throw PlanRejection.invalid("beatIntervalSeconds")
      }
      let beatIntervalMs = Int((min(5.0, max(0.2, intervalSeconds)) * 1000).rounded())

      guard let rawPhasesValue = present(map["phases"]) else { throw PlanRejection.missing("phases") }
      guard let rawPhases = rawPhasesValue as? [Any] else { throw PlanRejection.invalid("phases") }
      guard !rawPhases.isEmpty else { throw PlanRejection.missing("phases") }
      var phases: [WorkoutPhase] = []
      for rawPhase in rawPhases {
        guard let raw = rawPhase as? [String: Any] else { throw PlanRejection.invalid("phases") }
        guard let typeRaw = try string(raw, "type") else { throw PlanRejection.missing("type") }
        guard let type = PhaseType(rawValue: typeRaw) else { throw PlanRejection.invalid("type") }
        guard let cueRaw = try string(raw, "breathingCue") else {
          throw PlanRejection.missing("breathingCue")
        }
        guard let cue = BreathingCue(rawValue: cueRaw) else {
          throw PlanRejection.invalid("breathingCue")
        }
        guard let beats = try integral(raw, "beatCount") else { throw PlanRejection.missing("beatCount") }
        guard beats >= 1 else { throw PlanRejection.invalid("beatCount") }
        phases.append(WorkoutPhase(
          id: try string(raw, "id") ?? "",
          type: type,
          displayName: try string(raw, "displayName") ?? "",
          beatCount: Int(min(16.0, beats)),
          breathingCue: cue,
          metronomeTickSource: try string(raw, "metronomeTickSource") ?? "",
          completesRep: try bool(raw, "completesRep") ?? false,
          guidanceText: try guidanceText(raw)))
      }

      let countdown = try integral(map, "countdownSeconds") ?? 0
      guard countdown >= 0 else { throw PlanRejection.invalid("countdownSeconds") }

      let transitionSeconds = try number(map, "transitionIntervalSeconds") ?? 1.0
      guard transitionSeconds.isFinite, transitionSeconds > 0 else {
        throw PlanRejection.invalid("transitionIntervalSeconds")
      }
      let transitionMs = Int((min(3.0, max(0.2, transitionSeconds)) * 1000).rounded())

      let reminderMessages = try messages(map, "reminderMessages")

      return .success(DecodedPlan(
        beatIntervalMs: beatIntervalMs,
        countdownSeconds: Int(min(60.0, countdown)),
        transitionMs: transitionMs,
        phases: phases,
        breathingCueEnabled: try bool(map, "breathingCueEnabled") ?? true,
        reminderEnabled: try bool(map, "reminderEnabled") ?? false,
        reminderMessages: reminderMessages,
        isPreview: try bool(map, "isPreview") ?? false,
        guidanceCueEnabled: try bool(map, "guidanceCueEnabled") ?? true))
    } catch let rejection as PlanRejection {
      return .failure(rejection)
    } catch {
      return .failure(.invalid("plan"))
    }
  }

  /// nil for a missing key or an explicit null (NSNull from the Flutter codec).
  private static func present(_ value: Any?) -> Any? {
    guard let value, !(value is NSNull) else { return nil }
    return value
  }

  private static func isBoolean(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

  /// A non-Boolean NSNumber as Double; nil when missing; throws .invalid(key) otherwise.
  private static func number(_ map: [String: Any], _ key: String) throws -> Double? {
    guard let value = present(map[key]) else { return nil }
    guard let n = value as? NSNumber, !isBoolean(n) else { throw PlanRejection.invalid(key) }
    return n.doubleValue
  }

  /// Like `number`, but additionally requires a finite integral value (returned as Double so
  /// clamping happens before any Int conversion).
  private static func integral(_ map: [String: Any], _ key: String) throws -> Double? {
    guard let d = try number(map, key) else { return nil }
    guard d.isFinite, d == d.rounded() else { throw PlanRejection.invalid(key) }
    return d
  }

  private static func string(_ map: [String: Any], _ key: String) throws -> String? {
    guard let value = present(map[key]) else { return nil }
    guard let s = value as? String else { throw PlanRejection.invalid(key) }
    return s
  }

  /// Reminder messages (exercise-reminders design §3), in order: missing / null → [];
  /// non-array or non-String element → invalid; elements trimmed and blanks dropped; more than
  /// `reminderMaxMessages`, or any message longer than `reminderMaxMessageChars` Characters →
  /// invalid (rejected, never truncated). The Dart check (UTF-16 length ≤ 120) is never looser
  /// than this one, so a catalog that passes the Dart test always passes native.
  private static func messages(_ map: [String: Any], _ key: String) throws -> [String] {
    guard let value = present(map[key]) else { return [] }
    guard let raw = value as? [Any] else { throw PlanRejection.invalid(key) }
    var out: [String] = []
    for element in raw {
      guard let text = element as? String else { throw PlanRejection.invalid(key) }
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { out.append(trimmed) }
    }
    guard out.count <= reminderMaxMessages else { throw PlanRejection.invalid(key) }
    guard out.allSatisfy({ $0.count <= reminderMaxMessageChars }) else {
      throw PlanRejection.invalid(key)
    }
    return out
  }

  /// Phase guidance text (동작 안내): missing / null / blank → "" (no cue); non-String → invalid;
  /// longer than `guidanceMaxChars` Characters after trimming → invalid (rejected, never
  /// truncated). The trimmed text is stored. The Dart catalog cap (20 runes) is never looser.
  private static func guidanceText(_ raw: [String: Any]) throws -> String {
    guard let value = present(raw["guidanceText"]) else { return "" }
    guard let text = value as? String else { throw PlanRejection.invalid("guidanceText") }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count <= guidanceMaxChars else { throw PlanRejection.invalid("guidanceText") }
    return trimmed
  }

  /// Must be a Boolean NSNumber (Swift Bool / Flutter bool); numbers 0/1 are rejected.
  private static func bool(_ map: [String: Any], _ key: String) throws -> Bool? {
    guard let value = present(map[key]) else { return nil }
    guard let n = value as? NSNumber, isBoolean(n) else { throw PlanRejection.invalid(key) }
    return n.boolValue
  }
}

/// Identity of the stage a reminder callback was captured for: the engine's session
/// generation and segment token at capture time (exercise-reminders design §5.2).
struct StageTicket: Equatable {
  let generation: UInt64
  let segment: UInt64
}

// MARK: Reminder bounds + watchdog (exercise-reminders design §3, §5.3)

extension SessionTimeline {
  /// Spec max is 4 messages; 2× headroom. Defensive bound, never a content rule.
  static let reminderMaxMessages = 8
  /// ≥ 2.5× the longest catalog message; bounds the stall margin below.
  static let reminderMaxMessageChars = 120
  /// Max Characters of one phase's guidance text (Dart catalog cap is 20).
  static let guidanceMaxChars = 24
  /// No speech progress for this long while in the reminder stage = lost callback.
  static let reminderStallTimeoutNs: UInt64 = 30_000_000_000
  /// Constant backstop end of the reminder segment. Not derived from the text.
  static let reminderCeilingMs = 300_000
  /// Silence between one reminder cue and the next (user feedback; overrides spec §8's
  /// back-to-back rule). Applied as `postUtteranceDelay` on every cue EXCEPT the last, so the
  /// last didFinish → transition timing is unchanged. Internal tuning knob, not user-exposed.
  /// Far below `reminderStallTimeoutNs`; didFinish/didStart refresh liveness around the gap.
  static let reminderCueGapSeconds: TimeInterval = 0.8

  /// The ONLY acceptance rule for reminder callbacks (§5.2/§5.4). A callback is honoured only
  /// if it was captured for the current generation AND the current segment, and the engine
  /// is still in the reminder stage. Pure: no state, no logging.
  static func acceptsReminderCallback(_ ticket: StageTicket, current: StageTicket,
                                      inReminder: Bool) -> Bool {
    ticket == current && inReminder
  }

  /// The ONLY rule deciding whether a (possibly queued) guidance cue may still start: it
  /// must belong to the current stage, the engine must be in a workout phase state, and at
  /// least `minRemainingNs` of the phase must be left. Pure.
  static func guidanceStillValid(ticket: StageTicket, current: StageTicket,
                                 isPhaseState: Bool, remainingNs: Int64,
                                 minRemainingNs: UInt64 = 300_000_000) -> Bool {
    ticket == current && isPhaseState && remainingNs >= Int64(minRemainingNs)
  }

  /// True when more than `reminderStallTimeoutNs` passed since the last speech activity.
  /// Never traps; false when `nowNs < lastActivityNs`.
  static func reminderStalled(lastActivityNs: UInt64, nowNs: UInt64) -> Bool {
    deltaNs(nowNs, lastActivityNs) > Int64(reminderStallTimeoutNs)
  }
}

// MARK: - ReminderSpeaker (exercise-reminders design §4)

/// Minimal speech sink the ReminderSpeaker drives. The real implementation is VoiceGuide
/// (AVSpeechSynthesizer); RunnerTests use a fake. Handles are opaque identities compared with ===.
protocol ReminderSpeechOutput: AnyObject {
  /// Flush everything queued or speaking, immediately.
  func stopImmediately()
  /// Enqueue ONE utterance after whatever is queued (no pre-delay; `postDelay` seconds of
  /// silence before the next queued utterance starts) and return its handle.
  func enqueue(_ text: String, postDelay: TimeInterval) -> AnyObject
}

struct ReminderCallbacks {
  let cueStarted: (Int) -> Void   // 0-based index of the message that began speaking
  let progressed: () -> Void      // any speech progress for a tracked utterance (liveness)
  let finished: () -> Void        // the LAST message's didFinish — the only completion signal
}

/// Native counterpart of spec §23 ReminderPlayer. Main-confined. Plays messages as separate
/// queued utterances with a `reminderCueGapSeconds` pause between cues (user request, overrides
/// spec §8) and reports completion ONLY from the last utterance's real didFinish (spec §9).
/// The last cue gets no post-delay, so completion is not pushed back. No timer, no estimate.
final class ReminderSpeaker {
  private weak var output: ReminderSpeechOutput?   // VoiceGuide owns self
  private var handles: [AnyObject] = []
  private var callbacks: ReminderCallbacks?
  private(set) var isPlaying = false

  init(output: ReminderSpeechOutput) { self.output = output }

  /// Flushes any earlier playback once, then enqueues every message in order with no stop
  /// between them; every cue but the last carries the inter-cue gap. An empty list is a
  /// documented no-op (never a completion).
  func play(_ messages: [String], callbacks: ReminderCallbacks) {
    stop()
    guard !messages.isEmpty, let output else { return }
    let last = messages.count - 1
    handles = messages.enumerated().map { i, text in
      output.enqueue(text, postDelay: i < last ? SessionTimeline.reminderCueGapSeconds : 0)
    }
    self.callbacks = callbacks
    isPlaying = true
  }

  /// Clears tracking FIRST, then flushes, so any didCancel/didFinish the flush produces finds
  /// nothing tracked and is ignored.
  func stop() {
    handles = []
    callbacks = nil
    isPlaying = false
    output?.stopImmediately()
  }

  // Delegate events, already hopped to main by the caller.

  func didStart(_ handle: AnyObject) {
    guard let i = index(of: handle), let callbacks else { return }
    callbacks.cueStarted(i)
    callbacks.progressed()
  }

  func didProgress(_ handle: AnyObject) {
    guard index(of: handle) != nil else { return }
    callbacks?.progressed()
  }

  func didFinish(_ handle: AnyObject) {
    guard let i = index(of: handle), let callbacks else { return }
    guard i == handles.count - 1 else {
      callbacks.progressed()
      return
    }
    handles = []
    self.callbacks = nil
    isPlaying = false
    callbacks.finished()
  }

  /// Always ignored: a cancel only follows our own flush (stop, pause, replay, watchdog, or a
  /// countdown/rep utterance). A spontaneous system cancel is covered by the stall watchdog.
  func didCancel(_ handle: AnyObject) {}

  private func index(of handle: AnyObject) -> Int? {
    handles.firstIndex { $0 === handle }
  }
}

// MARK: - GuidanceSpeaker (phase-voice-cue design §3)

/// Speech sink for guidance and rep-count utterances. VoiceGuide implements it; RunnerTests use
/// a fake. `speakTracked` flushes anything speaking, speaks `text`, and returns its handle
/// (nil = nothing was spoken, e.g. no ko-KR voice).
protocol SpeechOutput: ReminderSpeechOutput {
  func speakTracked(_ text: String, rate: Float) -> AnyObject?
}

/// Fire-and-forget spoken phase cue (동작 안내). Main-confined. It owns no state the engine reads,
/// has no completion callback into the engine and never touches the clock: a cue is spoken now,
/// queued behind a rep-count utterance (and then started only if still valid), or dropped.
/// Priority: rep count > newest cue > older cue.
final class GuidanceSpeaker {
  enum Kind { case rep, guidance }

  private struct Current { let handle: AnyObject; let kind: Kind; let startedNs: UInt64 }
  private struct Pending {
    let text: String
    let ticket: StageTicket
    let isStillValid: (StageTicket) -> Bool
  }

  /// A rep utterance older than this is assumed to have lost its didFinish.
  static let repStaleNs: UInt64 = 3_000_000_000
  static let rate: Float = 0.5

  private weak var output: SpeechOutput?   // VoiceGuide owns self
  private let now: () -> UInt64
  private var current: Current?
  private var pending: Pending?

  init(output: SpeechOutput, now: @escaping () -> UInt64) {
    self.output = output
    self.now = now
  }

  /// Request a cue for a phase that just began.
  func cue(_ text: String, ticket: StageTicket, isStillValid: @escaping (StageTicket) -> Bool) {
    guard let output else { return }
    if let c = current, c.kind == .rep,
       SessionTimeline.deltaNs(now(), c.startedNs) > Int64(GuidanceSpeaker.repStaleNs) {
      // The rep utterance's didFinish was lost: re-baseline, flush, and re-validate.
      current = nil
      pending = nil
      output.stopImmediately()
      guard isStillValid(ticket) else { return }
      speakNow(text)
      return
    }
    guard let c = current else {
      speakNow(text)
      return
    }
    switch c.kind {
    case .guidance:
      // A new phase began, so the previous cue is stale: interrupt it (guidance only).
      current = nil
      output.stopImmediately()
      speakNow(text)
    case .rep:
      pending = Pending(text: text, ticket: ticket, isStillValid: isStillValid)
    }
  }

  /// A phase began with no cue to speak (toggle OFF or blank text): drop any pending cue and
  /// silence a stale guidance utterance. A rep utterance is never touched.
  func phaseBegan() {
    pending = nil
    if current?.kind == .guidance {
      current = nil
      output?.stopImmediately()
    }
  }

  /// A rep count utterance started (it already flushed the synthesizer): it owns the output.
  func repStarted(_ handle: AnyObject) {
    pending = nil
    current = Current(handle: handle, kind: .rep, startedNs: now())
  }

  func didFinish(_ handle: AnyObject) {
    guard let c = current, c.handle === handle else { return }
    current = nil
    guard let p = pending else { return }
    pending = nil
    if p.isStillValid(p.ticket) { speakNow(p.text) }
  }

  /// Same handling as didFinish: a cancelled rep must not strand a pending cue.
  func didCancel(_ handle: AnyObject) { didFinish(handle) }

  /// Stop / pause / fail: forget everything FIRST so late callbacks match nothing.
  func reset() {
    current = nil
    pending = nil
  }

  private func speakNow(_ text: String) {
    guard let output else { return }
    if let handle = output.speakTracked(text, rate: GuidanceSpeaker.rate) {
      current = Current(handle: handle, kind: .guidance, startedNs: now())
    }
  }
}

// MARK: - WorkoutEngine (generic executor + single source of truth)

private let engineLog = OSLog(subsystem: "rep_breath", category: "engine")
private let planErrorMessage = "운동 정보를 불러오지 못했어요. 다시 시작해주세요."

/// The ONLY caller of `emit()`. Holds the decoded plan and owns every state transition.
/// Contains ZERO exercise identifiers (AC-NFR-2.1/3.1). The segment clock is the time axis:
/// phase advance and rep increment happen ONLY in `handlePhaseElapsed` (beat-rhythm §4.5); no
/// audio completion ends a phase. The single audio callback that may end a stage is the LAST
/// reminder utterance's didFinish; a watchdog (stall 30 s / ceiling 300 s) covers a lost callback.
/// Threading (§4.2.1): every method runs on main; the clock posts its events to main.
private final class WorkoutEngine: NSObject, FlutterStreamHandler {
  private let session = AVAudioSession.sharedInstance()

  // Collaborators.
  private lazy var clock = PhaseClock(onEvent: { [weak self] event, seg in
    self?.handle(event, seg: seg)
  })
  private let metronome = MetronomePlayer()
  private let cuePlayer = BreathingCuePlayer()
  private let voice = VoiceGuide()

  // Event sink + snapshot fields.
  private var sink: FlutterEventSink?
  private var state: SessionState = .idle
  private var repCount = 0
  private var isPreview = false
  private var message: String?
  private var lastNowPlayingState: SessionState?

  // Decoded plan + start stages (§3.2).
  private var plan: DecodedPlan?
  private var startStages: [StartStage] = []
  private var stageIndex = 0

  // Position (main-owned, §4.2.1).
  private var currentPhaseIndex = 0
  private var currentBeat = 0                 // 1-based, phase states only
  private var countdownTotal = 0
  private var countdownRemaining = 0
  private var transitionType: TransitionType?

  // Async-callback guards (§5.1). Tokens start at 1 (the clock treats 0 as "not armed").
  private var generation: UInt64 = 0
  private var segmentToken: UInt64 = 0

  // Reminder stage (exercise-reminders design §5.2). Uptime ns, same base as the segment clock.
  private var reminderCueIndex = 0
  private var reminderLastActivityNs: UInt64 = 0

  private var currentTicket: StageTicket {
    StageTicket(generation: generation, segment: segmentToken)
  }

  private func accepts(_ t: StageTicket) -> Bool {
    SessionTimeline.acceptsReminderCallback(t, current: currentTicket,
                                            inReminder: state == .reminder)
  }

  // Pause bookkeeping (§5.3).
  private var pausedFrom: SessionState?
  private var frozen: FrozenPosition?

  // Session/interruption observers.
  private var observers: [NSObjectProtocol] = []

  override init() {
    super.init()
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
      object: session, queue: .main) { [weak self] note in
        guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          type == AVAudioSession.InterruptionType.began.rawValue else { return }
        // NO auto-resume on .ended (AC-NFR-8.3) — the .ended branch is intentionally absent.
        self?.pause()
      })
    observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
      object: session, queue: .main) { [weak self] note in
        guard let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
          reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
        self?.pause()
      })
    observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
      object: session, queue: .main) { [weak self] _ in
        self?.fail("오디오 연결이 초기화됐어요. 다시 시작해주세요.")
      })
    let remote = MPRemoteCommandCenter.shared()
    remote.playCommand.addTarget { [weak self] _ in
      DispatchQueue.main.async {
        do { try self?.resume() } catch { self?.fail("오디오를 재개하지 못했어요.") }
      }
      return .success
    }
    remote.pauseCommand.addTarget { [weak self] _ in
      DispatchQueue.main.async { self?.pause() }; return .success
    }
    remote.stopCommand.addTarget { [weak self] _ in
      DispatchQueue.main.async { self?.stop() }; return .success
    }
  }

  deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }

  // MARK: FlutterStreamHandler

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events; emitCurrentSnapshot(); return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? { sink = nil; return nil }

  // MARK: Settings (§6.2 clamp-only, §7 old keys dropped)

  private func validatedSettings(_ values: [String: Any]) -> [String: Any] {
    func number(_ raw: Any?) -> Double? {
      guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
      let d = n.doubleValue
      return d.isFinite ? d : nil
    }
    // 리듬 간격: tenths 5..20 (0.5–2.0 s), default/NaN → 1.0. Pre-clamped so huge values can't trap.
    let intervalSeconds = number(values["beatIntervalSeconds"]) ?? 1.0
    let tenths = min(20.0, max(5.0, (min(100.0, max(-100.0, intervalSeconds)) * 10).rounded()))
    let countdown = number(values["countdownSeconds"]).map { min(15.0, max(0.0, $0.rounded())) } ?? 5

    // phaseBeatCounts: opaque keys (non-empty, ≤ 64 chars, ≤ 32 entries); values exactly two
    // numbers each clamped 1..5; anything else dropped. Never a branch key.
    var beatCounts: [String: [Int]] = [:]
    if let raw = values["phaseBeatCounts"] as? [String: Any] {
      for key in raw.keys.sorted() where !key.isEmpty && key.count <= 64 {
        guard beatCounts.count < 32 else { break }
        guard let pair = raw[key] as? [Any], pair.count == 2 else { continue }
        let beats = pair.compactMap(number).map { Int(min(5.0, max(1.0, $0.rounded()))) }
        if beats.count == 2 { beatCounts[key] = beats }
      }
    }
    return [
      "exerciseId": values["exerciseId"] as? String ?? "",
      "beatIntervalSeconds": tenths / 10.0,
      "phaseBeatCounts": beatCounts,
      "countdownSeconds": Int(countdown),
      "reminderEnabled": values["reminderEnabled"] as? Bool ?? false,
      "breathingCueEnabled": values["breathingCueEnabled"] as? Bool ?? true,
      "guidanceCueEnabled": values["guidanceCueEnabled"] as? Bool ?? true,
    ]
  }

  func loadSettings() -> [String: Any] {
    validatedSettings(UserDefaults.standard.dictionary(forKey: "workoutConfig") ?? [:])
  }

  /// Replaces the whole dictionary, so the old firstPhaseDuration/secondPhaseDuration keys are
  /// dropped on the first save (§7).
  func saveSettings(_ values: [String: Any]) {
    UserDefaults.standard.set(validatedSettings(values), forKey: "workoutConfig")
  }

  // MARK: Control surface

  /// Decode {plan: <map>}, validate (§6.2) BEFORE activation, activate the session + keep-alive,
  /// and begin the start stages (§3.2).
  func start(_ arguments: [String: Any]) throws {
    stopEverything(emitState: false)
    guard let planMap = arguments["plan"] as? [String: Any] else {
      os_log("plan rejected: missing plan", log: engineLog, type: .error)
      fail(planErrorMessage); return
    }
    let decoded: DecodedPlan
    switch SessionTimeline.validatePlan(planMap) {
    case .success(let value):
      decoded = value
    case .failure(let rejection):
      let key: String
      switch rejection {
      case .missing(let k): key = "missing \(k)"
      case .invalid(let k): key = "invalid \(k)"
      }
      os_log("plan rejected: %{public}@", log: engineLog, type: .error, key)
      fail(planErrorMessage); return
    }
    // ko-KR voice guard runs BEFORE activate() so a failed start never leaves the session active.
    guard voice.hasKoreanVoice else {
      os_log("no ko-KR voice", log: engineLog, type: .error)
      fail("기기 설정에서 한국어 음성 데이터를 확인해주세요."); return
    }

    plan = decoded
    isPreview = decoded.isPreview
    repCount = 0
    currentPhaseIndex = 0
    message = nil

    do {
      try activate()
    } catch {
      os_log("audio session activation failed", log: engineLog, type: .error)
      fail("오디오를 준비하지 못했어요. 다시 시작해주세요."); return
    }
    // Keep-alive must be playing before stage 0 (§5.4).
    do {
      try clock.startKeepAlive(session: session)
    } catch {
      os_log("keep-alive start failed", log: engineLog, type: .error)
      fail("백그라운드 재생을 준비하지 못했어요."); return
    }

    generation += 1
    segmentToken += 1
    startStages = SessionTimeline.startSequence(
      reminderPresent: decoded.reminderEnabled && !decoded.isPreview
        && !decoded.reminderMessages.isEmpty,
      countdownSeconds: decoded.countdownSeconds,
      transitionMs: decoded.transitionMs,
      isPreview: decoded.isPreview)
    stageIndex = 0
    let now = DispatchTime.now().uptimeNanoseconds
    if startStages.isEmpty {
      enterPhase(0, at: now)
    } else {
      enterStage(0, at: now)
    }
  }

  /// Re-emits the current snapshot (onListen + `requestSnapshot`, §5.4). Valid in every state.
  func emitCurrentSnapshot() {
    emit()
  }

  // MARK: Segment arming (§4.4 — the only armSegment form)

  private func arm(startNs: UInt64, intervalNs: UInt64, beats: Int, endNs: UInt64,
                   capOnly: Bool, lastBeatFired: Int = 0) {
    segmentToken += 1
    clock.armSegment(Segment(token: segmentToken, startNs: startNs, intervalNs: intervalNs,
                             beats: beats, endNs: endNs, capOnly: capOnly),
                     lastBeatFired: lastBeatFired)
  }

  // MARK: Start stages (§3.2, §3.3) — every entry is arm → emit → audio

  private func enterStage(_ index: Int, at anchorNs: UInt64) {
    guard let plan else { return }
    guard index < startStages.count else { enterPhase(0, at: anchorNs); return }
    stageIndex = index
    currentBeat = 0
    switch startStages[index] {
    case .reminder:
      state = .reminder
      transitionType = nil
      countdownRemaining = 0
      reminderCueIndex = 0
      reminderLastActivityNs = anchorNs
      // Constant ceiling, never derived from the text; completion is the last didFinish.
      let ceilNs = UInt64(SessionTimeline.reminderCeilingMs) * 1_000_000
      arm(startNs: anchorNs, intervalNs: ceilNs, beats: 0, endNs: anchorNs + ceilNs, capOnly: true)
      let ticket = currentTicket                   // captured AFTER arming
      emit()
      voice.reminder.play(plan.reminderMessages, callbacks: ReminderCallbacks(
        cueStarted: { [weak self] index in
          guard let self, self.accepts(ticket) else { return }
          self.reminderLastActivityNs = DispatchTime.now().uptimeNanoseconds
          if index != self.reminderCueIndex {
            self.reminderCueIndex = index
            self.emit()
          }
        },
        progressed: { [weak self] in
          guard let self, self.accepts(ticket) else { return }
          self.reminderLastActivityNs = DispatchTime.now().uptimeNanoseconds
        },
        finished: { [weak self] in
          guard let self, self.accepts(ticket) else { return }
          self.reminderDidFinish()
        }))
    case .transition(let type, let durationMs):
      state = .transition
      transitionType = type
      countdownRemaining = 0
      let lenNs = UInt64(durationMs) * 1_000_000
      arm(startNs: anchorNs, intervalNs: lenNs, beats: 0, endNs: anchorNs + lenNs, capOnly: false)
      emit()                                       // no audio in a transition
    case .countdown(let seconds):
      state = .countdown
      transitionType = nil
      countdownTotal = seconds
      countdownRemaining = seconds
      let secondNs: UInt64 = 1_000_000_000
      arm(startNs: anchorNs, intervalNs: secondNs, beats: seconds,
          endNs: anchorNs + UInt64(seconds) * secondNs, capOnly: false)
      emit()
      voice.speakCountdownNumber(seconds)
    }
  }

  private func advanceStage(at anchorNs: UInt64) {
    enterStage(stageIndex + 1, at: anchorNs)
  }

  /// The last reminder utterance finished (guarded closure): drop the watchdog, continue at now.
  private func reminderDidFinish() {
    segmentToken += 1
    clock.cancel()
    advanceStage(at: DispatchTime.now().uptimeNanoseconds)
  }

  /// Lost-callback safety net (design §5.3): speech stalled or the constant ceiling was reached.
  /// Silences the speaker and continues at now; never fatal, never a duration estimate.
  private func reminderWatchdogFired(_ reason: String) {
    os_log("reminder watchdog fired: %{public}@", log: engineLog, type: .error, reason)
    voice.stopSpeaking()
    segmentToken += 1
    clock.cancel()
    advanceStage(at: DispatchTime.now().uptimeNanoseconds)
  }

  // MARK: Clock events (§4.2.1 — main thread)

  private func handle(_ event: DueEvent, seg: UInt64) {
    guard seg == segmentToken else { return }        // stale segment / earlier generation
    switch event {
    case .none:
      return
    case .heartbeat:
      clock.assertKeepAlive(session: session) { [weak self] in
        os_log("keep-alive restart failed", log: engineLog, type: .error)
        self?.fail("백그라운드 재생을 준비하지 못했어요.")
      }
      let now = DispatchTime.now().uptimeNanoseconds   // same base as anchorNs / segment clock
      if state == .reminder,
        SessionTimeline.reminderStalled(lastActivityNs: reminderLastActivityNs, nowNs: now) {
        reminderWatchdogFired("stalled")
      }
    case .beat(let k):
      handleBeat(k)
    case .segmentEnd(let scheduledEndNs):
      handleSegmentEnd(scheduledEndNs: scheduledEndNs)
    }
  }

  private func handleBeat(_ k: Int) {
    switch state {
    case .countdown:
      countdownRemaining = countdownTotal - k
      emit()
      voice.speakCountdownNumber(countdownRemaining)
    case .breathingPreparation, .firstPhase, .secondPhase:
      guard let plan, plan.phases.indices.contains(currentPhaseIndex) else { return }
      currentBeat = k + 1
      metronome.tick(plan.phases[currentPhaseIndex].metronomeTickSource)
      emit()
    default:
      break
    }
  }

  private func handleSegmentEnd(scheduledEndNs: UInt64) {
    switch state {
    case .reminder:
      // Ceiling reached before the last utterance finished: watchdog backstop.
      reminderWatchdogFired("ceiling")
    case .transition, .countdown:
      advanceStage(at: anchor(after: scheduledEndNs))
    case .breathingPreparation, .firstPhase, .secondPhase:
      handlePhaseElapsed(scheduledEndNs: scheduledEndNs)
    default:
      break
    }
  }

  /// Drift-free anchor (§4.3): the scheduled end unless main is > 250 ms late.
  private func anchor(after scheduledEndNs: UInt64) -> UInt64 {
    let now = DispatchTime.now().uptimeNanoseconds
    let a = SessionTimeline.nextAnchor(scheduledEndNs: scheduledEndNs, nowNs: now)
    if a.reanchored {
      let lateMs = SessionTimeline.deltaNs(now, scheduledEndNs) / 1_000_000
      os_log("clock re-anchored, late by %{public}lld ms", log: engineLog, type: .error, lateMs)
    }
    return a.anchorNs
  }

  // MARK: Per-phase execution (§4.4)

  private func enterPhase(_ index: Int, at startNs: UInt64) {
    guard let plan, plan.phases.indices.contains(index) else { stop(); return }
    let phase = plan.phases[index]
    currentPhaseIndex = index
    currentBeat = 1
    transitionType = nil
    countdownRemaining = 0
    state = runningState(forPhaseAt: index)
    let intervalNs = UInt64(plan.beatIntervalMs) * 1_000_000
    arm(startNs: startNs, intervalNs: intervalNs, beats: phase.beatCount,
        endNs: startNs + UInt64(phase.beatCount) * intervalNs, capOnly: false)
    emit()
    // Breathing Cue: one-shot at phase entry; never part of time math (§4.4 step 4).
    if plan.breathingCueEnabled, phase.breathingCue != .hold, phase.breathingCue != .none {
      cuePlayer.fire(phase.breathingCue)
    }
    // Guidance cue (동작 안내): fire-and-forget beside the breathing cue; never part of time math.
    if plan.guidanceCueEnabled, !phase.guidanceText.isEmpty {
      voice.guidance.cue(phase.guidanceText, ticket: currentTicket,
                         isStillValid: { [weak self] t in self?.guidanceStillValid(t) ?? false })
    } else {
      voice.guidance.phaseBegan()
    }
    metronome.tick(phase.metronomeTickSource)       // beat 1 at t = 0
  }

  /// Gathers the inputs of the pure `SessionTimeline.guidanceStillValid` rule.
  private func guidanceStillValid(_ t: StageTicket) -> Bool {
    let nowNs = DispatchTime.now().uptimeNanoseconds
    guard let pos = clock.position(nowNs: nowNs) else { return false }
    let remaining = pos.segment.endNs >= nowNs
      ? Int64(clamping: pos.segment.endNs - nowNs) : 0
    let inPhase = state == .breathingPreparation || state == .firstPhase || state == .secondPhase
    return SessionTimeline.guidanceStillValid(ticket: t, current: currentTicket,
                                              isPhaseState: inPhase, remainingNs: remaining)
  }

  /// In-phase running state derived from the phase's POSITION only. No exercise knowledge: a
  /// breathingPreparation type maps to breathingPreparation, else the Nth non-prep phase maps to
  /// first/second by order.
  private func runningState(forPhaseAt index: Int) -> SessionState {
    guard let phases = plan?.phases, phases.indices.contains(index) else { return .firstPhase }
    if phases[index].type == .breathingPreparation { return .breathingPreparation }
    var nonPrepOrdinal = 0
    for i in 0...index where phases[i].type != .breathingPreparation {
      nonPrepOrdinal += 1
    }
    return nonPrepOrdinal <= 1 ? .firstPhase : .secondPhase
  }

  /// The ONLY place a phase advances or a rep is counted (§4.5, AC-NFR-1.1).
  private func handlePhaseElapsed(scheduledEndNs: UInt64) {
    guard let plan, plan.phases.indices.contains(currentPhaseIndex) else { stop(); return }
    let next = anchor(after: scheduledEndNs)
    let finished = plan.phases[currentPhaseIndex]

    if isPreview {
      // Preview runs phases[0..n-1] exactly once; ignore completesRep; auto-stop on the last.
      let nextIndex = currentPhaseIndex + 1
      if nextIndex >= plan.phases.count {
        stop()
      } else {
        enterPhase(nextIndex, at: next)
      }
      return
    }

    if finished.completesRep {
      repCount += 1
      state = .repCompleted
      emit()                                         // one snapshot, timing fields 0 (§1.7)
      voice.speakRepCount(repCount)
    }
    enterPhase((currentPhaseIndex + 1) % plan.phases.count, at: next)
  }

  // MARK: pause / resume / stop (§5.2, §5.3)

  func pause() {
    switch state {
    case .reminder, .transition, .countdown, .breathingPreparation, .firstPhase, .secondPhase,
         .repCompleted:
      break
    default:
      return // no-op (idle / paused / stopped / completed / error / unsupported)
    }
    pausedFrom = state
    frozen = clock.freeze()
    segmentToken += 1                                // freeze() cancelled the clock
    let beatIndex = frozen?.beatIndex ?? 0
    switch state {
    case .countdown:
      countdownRemaining = max(1, countdownTotal - beatIndex)
    case .breathingPreparation, .firstPhase, .secondPhase:
      currentBeat = beatIndex + 1
    default:
      break
    }
    teardownAudio()
    generation += 1
    segmentToken += 1
    state = .paused
    emit()
  }

  func resume() throws {
    guard state == .paused, let from = pausedFrom, let plan else { return }
    do {
      try activate()
      try clock.startKeepAlive(session: session) // keep-alive BEFORE re-arming
    } catch {
      os_log("resume activation failed", log: engineLog, type: .error)
      fail("오디오를 재개하지 못했어요."); return
    }
    generation += 1
    segmentToken += 1
    let beatIndex = frozen?.beatIndex ?? 0
    pausedFrom = nil
    frozen = nil
    let now = DispatchTime.now().uptimeNanoseconds

    switch from {
    case .reminder, .transition:
      // Reminder replays from the first cue under a fresh watchdog; transition restarts a full gap.
      enterStage(stageIndex, at: now)
    case .countdown:
      let k = min(beatIndex, max(0, countdownTotal - 1))
      let secondNs: UInt64 = 1_000_000_000
      let startNs = rewound(now, UInt64(k) * secondNs)
      state = .countdown
      countdownRemaining = countdownTotal - k
      arm(startNs: startNs, intervalNs: secondNs, beats: countdownTotal,
          endNs: startNs + UInt64(countdownTotal) * secondNs, capOnly: false, lastBeatFired: k)
      emit()
      voice.speakCountdownNumber(countdownRemaining)
    case .breathingPreparation, .firstPhase, .secondPhase:
      guard plan.phases.indices.contains(currentPhaseIndex) else { stop(); return }
      let phase = plan.phases[currentPhaseIndex]
      let k = min(beatIndex, max(0, phase.beatCount - 1))
      let intervalNs = UInt64(plan.beatIntervalMs) * 1_000_000
      let startNs = rewound(now, UInt64(k) * intervalNs)
      state = runningState(forPhaseAt: currentPhaseIndex)
      currentBeat = k + 1
      arm(startNs: startNs, intervalNs: intervalNs, beats: phase.beatCount,
          endNs: startNs + UInt64(phase.beatCount) * intervalNs, capOnly: false, lastBeatFired: k)
      emit()
      metronome.tick(phase.metronomeTickSource)     // that beat's tick; no cue re-fire
    case .repCompleted:
      // repCompleted is instantaneous: resume as the entry of the next phase.
      enterPhase((currentPhaseIndex + 1) % plan.phases.count, at: now)
    default:
      stop()
    }
  }

  /// A duration subtracted from a clock time, saturating at 0 (§5.3).
  private func rewound(_ nowNs: UInt64, _ offsetNs: UInt64) -> UInt64 {
    nowNs - min(nowNs, offsetNs)
  }

  func stop() {
    stopEverything(emitState: true)
  }

  func fail(_ text: String) {
    stopEverything(emitState: false)
    state = .error
    message = text
    emit()
  }

  /// Immediate, total teardown valid from ANY state (§5.2). `emitState` false during start's
  /// pre-clean so we don't flash a stopped snapshot before the new session begins.
  private func stopEverything(emitState: Bool) {
    generation += 1
    segmentToken += 1
    clock.cancel()                 // reminder watchdog, transition, countdown, phase clock
    teardownAudio()
    reminderCueIndex = 0
    reminderLastActivityNs = 0
    plan = nil
    startStages = []
    stageIndex = 0
    transitionType = nil
    countdownTotal = 0
    countdownRemaining = 0
    currentBeat = 0
    pausedFrom = nil
    frozen = nil
    if emitState {
      state = .stopped
      isPreview = false
      message = nil
      lastNowPlayingState = nil
      emit()
    }
  }

  /// Metronome, cue, voice (reminder/countdown/rep), keep-alive off; session deactivated.
  private func teardownAudio() {
    metronome.stopAll()
    cuePlayer.stopAll()
    voice.stopSpeaking()
    clock.stopKeepAlive()
    if active { try? session.setActive(false, options: [.notifyOthersOnDeactivation]) }
    active = false
  }

  // MARK: Session activation

  private var active = false

  private func activate() throws {
    try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
    try session.setActive(true)
    active = true
  }

  // MARK: Emit (the only producer of SessionSnapshot, §1.7)

  private static func isPhaseState(_ s: SessionState?) -> Bool {
    s == .breathingPreparation || s == .firstPhase || s == .secondPhase
  }

  private func emit() {
    var values: [String: Any] = [
      "state": state.rawValue,
      "repCount": repCount,
      "isPreview": isPreview,
    ]
    // The state whose position fields are reported (paused reports where it was paused).
    let position = state == .paused ? pausedFrom : state
    let inPhase = WorkoutEngine.isPhaseState(state)
    let pausedInPhase = state == .paused && WorkoutEngine.isPhaseState(pausedFrom)

    var beat = 0, beatTotal = 0
    var durationMs: Int64 = 0, remainingMs: Int64 = 0, startedAtMs: Int64 = 0, endsAtMs: Int64 = 0

    if let plan {
      values["beatIntervalMs"] = plan.beatIntervalMs
      if position == .transition, let transitionType {
        values["transitionType"] = transitionType.rawValue
      }
      if position == .countdown {
        values["countdownRemaining"] = countdownRemaining
      }
      if state == .reminder, plan.reminderMessages.indices.contains(reminderCueIndex) {
        values["reminderCueIndex"] = reminderCueIndex
        values["reminderCueCount"] = plan.reminderMessages.count
        values["reminderCueText"] = plan.reminderMessages[reminderCueIndex]
      }
      let phaseContext = inPhase || pausedInPhase || position == .repCompleted
      if phaseContext, plan.phases.indices.contains(currentPhaseIndex) {
        let phase = plan.phases[currentPhaseIndex]
        values["currentPhaseId"] = phase.id
        values["currentPhaseLabel"] = phase.displayName
        values["currentPhaseType"] = phase.type.rawValue
        if inPhase || pausedInPhase {
          beat = currentBeat
          beatTotal = phase.beatCount
          durationMs = Int64(SessionTimeline.phaseDurationMs(beatIntervalMs: plan.beatIntervalMs,
                                                             beatCount: phase.beatCount))
        }
      }
      // Phase-timing rule: only phase states read the live clock; paused-in-phase uses the
      // frozen remainder with epoch fields 0; every other state reports 0.
      if inPhase, let pos = clock.position(nowNs: DispatchTime.now().uptimeNanoseconds) {
        let epochNowMs = Int64((Date().timeIntervalSince1970 * 1000).rounded())
        let seg = pos.segment
        startedAtMs = epochNowMs + SessionTimeline.deltaNs(seg.startNs, pos.nowNs) / 1_000_000
        endsAtMs = epochNowMs + SessionTimeline.deltaNs(seg.endNs, pos.nowNs) / 1_000_000
        remainingMs = max(0, SessionTimeline.deltaNs(seg.endNs, pos.nowNs) / 1_000_000)
      } else if pausedInPhase {
        remainingMs = frozen?.remainingMs ?? 0
      }
      if !inPhase && !pausedInPhase { durationMs = 0 }
    }
    values["currentBeat"] = beat
    values["beatTotal"] = beatTotal
    values["phaseDurationMs"] = NSNumber(value: durationMs)
    values["phaseRemainingMs"] = NSNumber(value: remainingMs)
    values["phaseStartedAtMs"] = NSNumber(value: startedAtMs)
    values["phaseEndsAtMs"] = NSNumber(value: endsAtMs)
    if let message { values["message"] = message }
    sink?(values)
    if state != lastNowPlayingState {
      lastNowPlayingState = state
      updateNowPlaying()
    }
  }

  private func updateNowPlaying() {
    if state == .idle || state == .error || state == .stopped || state == .unsupported || state == .completed {
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    } else {
      MPNowPlayingInfoCenter.default().nowPlayingInfo = [
        MPMediaItemPropertyTitle: "Rep Breath",
        MPMediaItemPropertyArtist: state == .paused ? "일시정지" : "운동 안내",
        MPNowPlayingInfoPropertyIsLiveStream: true,
        MPNowPlayingInfoPropertyPlaybackRate: state == .paused ? 0.0 : 1.0,
      ]
    }
  }
}

// MARK: - PhaseClock (§4.1, §4.2, §4.2.1) — segment clock that survives backgrounding

/// Snapshot of the armed segment taken by freeze() (§5.3 formulas), before the timer is cancelled.
private struct FrozenPosition {
  let segment: Segment
  let elapsedNs: UInt64     // clamped to [0, len − 1] (§5.3)
  let beatIndex: Int        // 0-based; 0 for beat-less segments
  let remainingMs: Int64    // ≥ 0
}

/// Live read for emit(): the armed segment plus the uptime at which it was read.
private struct SegmentPosition { let segment: Segment; let nowNs: UInt64 }

/// One-shot DispatchSourceTimer on a dedicated serial queue that walks a `Segment` (beats, end,
/// ≥1 Hz heartbeat) via the pure `SessionTimeline.due`, PLUS a near-silent keep-alive stream that
/// holds the process alive in the background under UIBackgroundModes:[audio].
/// Thread ownership (§4.2.1): segment/cursor/timer/currentToken are confined to `queue`; the public
/// API is main-only and runs inside `queue.sync`. The fire handler never reads engine state.
private final class PhaseClock {
  private let queue = DispatchQueue(label: "rep_breath.phaseclock")
  private let onEvent: (DueEvent, UInt64) -> Void   // delivered on main with the segment token

  // Queue-confined.
  private var segment: Segment?
  private var cursor = ClockCursor(lastBeatFired: 0, lastHeartbeatNs: 0)
  private var timer: DispatchSourceTimer?
  private var currentToken: UInt64 = 0               // 0 ⇔ not armed

  // Keep-alive (main-only).
  private var keepAlive: AVAudioPlayer?

  init(onEvent: @escaping (DueEvent, UInt64) -> Void) {
    self.onEvent = onEvent
  }

  // MARK: Public API (main only)

  func armSegment(_ segment: Segment, lastBeatFired: Int = 0) {
    queue.sync {
      cancelTimerLocked()
      self.segment = segment
      currentToken = segment.token
      cursor = ClockCursor(lastBeatFired: lastBeatFired,
                           lastHeartbeatNs: DispatchTime.now().uptimeNanoseconds)
      let first = SessionTimeline.nextDeadline(segment: segment, cursor: cursor)
      let t = DispatchSource.makeTimerSource(queue: queue)
      t.setEventHandler { [weak self] in self?.fire() }
      t.schedule(deadline: DispatchTime(uptimeNanoseconds: first), repeating: .never,
                 leeway: .milliseconds(2))
      t.resume()                                    // exactly once; never suspended
      timer = t
    }
  }

  func cancel() {
    queue.sync { cancelLocked() }
  }

  /// Position of the armed segment (§5.3 signed formulas), then cancel. nil iff not armed.
  func freeze() -> FrozenPosition? {
    queue.sync {
      defer { cancelLocked() }
      guard currentToken != 0, let seg = segment else { return nil }
      let nowNs = DispatchTime.now().uptimeNanoseconds
      let lenNs = Int64(clamping: seg.endNs - seg.startNs)       // ≥ 0 by construction
      let elapsedNs = UInt64(max(0, min(SessionTimeline.deltaNs(nowNs, seg.startNs), lenNs - 1)))
      let beatIndex = seg.beats > 0
        ? SessionTimeline.beatIndex(elapsedNs: elapsedNs, intervalNs: seg.intervalNs, beats: seg.beats)
        : 0
      let remainingMs = max(0, SessionTimeline.deltaNs(seg.endNs, nowNs) / 1_000_000)
      return FrozenPosition(segment: seg, elapsedNs: elapsedNs, beatIndex: beatIndex,
                            remainingMs: remainingMs)
    }
  }

  /// Live read for emit(). nil iff not armed.
  func position(nowNs: UInt64) -> SegmentPosition? {
    queue.sync {
      guard currentToken != 0, let seg = segment else { return nil }
      return SegmentPosition(segment: seg, nowNs: nowNs)
    }
  }

  // MARK: Queue-local

  private func fire() {
    guard let segment else { return }
    let r = SessionTimeline.due(nowNs: DispatchTime.now().uptimeNanoseconds,
                                segment: segment, currentToken: currentToken, cursor: cursor)
    cursor = r.cursor                                         // 1. bookkeeping first
    if r.event != .none {                                     // 2. post with queue-owned token
      let event = r.event, seg = currentToken, deliver = onEvent
      DispatchQueue.main.async { deliver(event, seg) }
    }
    if let d = r.nextDeadlineNs {                             // 3. reschedule the one-shot
      timer?.schedule(deadline: DispatchTime(uptimeNanoseconds: d), repeating: .never,
                      leeway: .milliseconds(2))
    }
  }

  private func cancelLocked() {
    cancelTimerLocked()
    currentToken = 0
    segment = nil
  }

  private func cancelTimerLocked() {
    timer?.cancel()
    timer = nil
  }

  // MARK: Keep-alive stream (§2.2)

  /// Start (or restart) a near-silent looping stream on the active session BEFORE arming the clock.
  func startKeepAlive(session: AVAudioSession) throws {
    stopKeepAlive()
    let url = try PhaseClock.silentKeepAliveURL()
    let player = try AVAudioPlayer(contentsOf: url)
    player.numberOfLoops = -1
    player.volume = 0.0
    guard player.play() else {
      throw NSError(domain: "rep_breath.keepalive", code: -1)
    }
    keepAlive = player
  }

  func stopKeepAlive() {
    keepAlive?.stop()
    keepAlive = nil
  }

  /// Per-second watchdog: if the OS evicted the keep-alive while the session is active, restart it;
  /// if the restart fails, report fatal via `onFailure` (§2.7).
  func assertKeepAlive(session: AVAudioSession, onFailure: () -> Void) {
    guard keepAlive != nil else { return }
    if keepAlive?.isPlaying == true { return }
    do {
      try startKeepAlive(session: session)
    } catch {
      onFailure()
    }
  }

  /// Build (once) a tiny silent PCM WAV in the temp directory so no new bundle asset / pubspec
  /// change is needed. 0.5s of 8kHz mono 16-bit silence is enough to keep the stream looping.
  private static var cachedSilentURL: URL?
  private static func silentKeepAliveURL() throws -> URL {
    if let cached = cachedSilentURL, FileManager.default.fileExists(atPath: cached.path) {
      return cached
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("rep_breath_silence.wav")
    let sampleRate = 8000
    let seconds = 1
    let numSamples = sampleRate * seconds
    let bytesPerSample = 2
    let dataSize = numSamples * bytesPerSample
    var data = Data()
    func append(_ string: String) { data.append(string.data(using: .ascii)!) }
    func appendUInt32LE(_ value: UInt32) {
      var v = value.littleEndian
      withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }
    func appendUInt16LE(_ value: UInt16) {
      var v = value.littleEndian
      withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }
    append("RIFF")
    appendUInt32LE(UInt32(36 + dataSize))
    append("WAVE")
    append("fmt ")
    appendUInt32LE(16)                         // PCM fmt chunk size
    appendUInt16LE(1)                          // PCM format
    appendUInt16LE(1)                          // mono
    appendUInt32LE(UInt32(sampleRate))
    appendUInt32LE(UInt32(sampleRate * bytesPerSample)) // byte rate
    appendUInt16LE(UInt16(bytesPerSample))     // block align
    appendUInt16LE(16)                         // bits per sample
    append("data")
    appendUInt32LE(UInt32(dataSize))
    data.append(Data(count: dataSize))         // silence
    try data.write(to: url, options: .atomic)
    cachedSilentURL = url
    return url
  }
}

// MARK: - MetronomePlayer (§4.4)

/// No timer of its own: the engine calls `tick` only on phase entry and phase beat events, so the
/// metronome can never advance a phase or tick in reminder/transition/countdown. One cached
/// AVAudioPlayer per tick source; a missing asset is a non-fatal silent skip.
private final class MetronomePlayer {
  private var players: [String: AVAudioPlayer] = [:]

  func tick(_ source: String) {
    guard let player = player(for: source) else { return } // silent skip (non-fatal)
    player.currentTime = 0
    player.play()
  }

  func stopAll() {
    for player in players.values {
      player.stop()
      player.currentTime = 0
    }
  }

  private func player(for source: String) -> AVAudioPlayer? {
    if let cached = players[source] { return cached }
    guard let url = AssetLoader.url(for: source),
      let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
    player.prepareToPlay()
    players[source] = player
    return player
  }
}

// MARK: - BreathingCuePlayer (§2.4)

/// Two preloaded one-shot players. `fire(cue)` plays once and returns immediately; hold/none no-op.
/// Cue length is never part of time math. Missing asset is a non-fatal silent skip.
private final class BreathingCuePlayer {
  private var inhale: AVAudioPlayer?
  private var exhale: AVAudioPlayer?

  init() {
    inhale = BreathingCuePlayer.preload("inhale")
    exhale = BreathingCuePlayer.preload("exhale")
  }

  private static func preload(_ name: String) -> AVAudioPlayer? {
    guard let url = AssetLoader.url(for: name) else { return nil }
    let p = try? AVAudioPlayer(contentsOf: url)
    p?.prepareToPlay()
    return p
  }

  func fire(_ cue: BreathingCue) {
    switch cue {
    case .inhale:
      inhale?.currentTime = 0
      inhale?.play()
    case .exhale:
      exhale?.currentTime = 0
      exhale?.play()
    case .hold, .none:
      break // no-op
    }
  }

  func stopAll() {
    inhale?.stop()
    inhale?.currentTime = 0
    exhale?.stop()
    exhale?.currentTime = 0
  }
}

// MARK: - VoiceGuide (§3.3, NFR-10)

/// Korean-only AVSpeechSynthesizer. Three roles: Reminder, Countdown, Rep Count. Its delegate's
/// only stage-ending use is the last reminder utterance's didFinish (via ReminderSpeaker; the
/// engine's watchdog covers a lost callback). Countdown/rep utterances never drive state.
private final class VoiceGuide: NSObject, AVSpeechSynthesizerDelegate, SpeechOutput {
  private let speech = AVSpeechSynthesizer()
  /// Reminder playback; main-confined (delegate events are hopped to main before reaching it).
  lazy var reminder = ReminderSpeaker(output: self)
  /// Phase guidance cue (동작 안내); main-confined, arbitrates against the rep count.
  lazy var guidance = GuidanceSpeaker(output: self,
                                      now: { DispatchTime.now().uptimeNanoseconds })

  override init() {
    super.init()
    speech.delegate = self
  }

  var hasKoreanVoice: Bool { AVSpeechSynthesisVoice(language: "ko-KR") != nil }

  // MARK: ReminderSpeechOutput

  func stopImmediately() {
    speech.stopSpeaking(at: .immediate)
  }

  /// Queues one reminder utterance after whatever is queued. `postDelay` is the silence before
  /// the next queued utterance (ReminderSpeaker passes 0 for the last cue).
  func enqueue(_ text: String, postDelay: TimeInterval) -> AnyObject {
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = AVSpeechSynthesisVoice(language: "ko-KR")
    utterance.rate = 0.5
    utterance.volume = 1
    utterance.preUtteranceDelay = 0
    utterance.postUtteranceDelay = postDelay
    speech.speak(utterance)
    return utterance
  }

  // MARK: SpeechOutput

  func speakTracked(_ text: String, rate: Float) -> AnyObject? {
    guard hasKoreanVoice else { return nil }
    return speak(text, rate: rate)
  }

  /// Countdown Voice — Sino-Korean number per second ("오", "사", "삼", "이", "일").
  func speakCountdownNumber(_ n: Int) {
    speak(VoiceGuide.sinoKorean(n), rate: 0.5)
  }

  /// Rep Count Voice — spoken at REP COMPLETION using 순우리말 ordinals 1..20, then Sino fallback.
  func speakRepCount(_ count: Int) {
    if let utterance = speak(VoiceGuide.ordinal(count), rate: 0.5) {
      guidance.repStarted(utterance)
    }
  }

  /// Clears reminder tracking, then flushes the synthesizer (also silences countdown/rep).
  func stopSpeaking() {
    guidance.reset()
    reminder.stop()
  }

  @discardableResult
  private func speak(_ text: String, rate: Float) -> AVSpeechUtterance? {
    guard !text.isEmpty else { return nil }
    speech.stopSpeaking(at: .immediate)
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = AVSpeechSynthesisVoice(language: "ko-KR")
    utterance.rate = rate
    utterance.volume = 1
    speech.speak(utterance)
    return utterance
  }

  // MARK: AVSpeechSynthesizerDelegate (delegate thread not guaranteed → hop to main)

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in self?.reminder.didStart(utterance) }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                         willSpeakRangeOfSpeechString characterRange: NSRange,
                         utterance: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in self?.reminder.didProgress(utterance) }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in
      self?.reminder.didFinish(utterance)
      self?.guidance.didFinish(utterance)
    }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in
      self?.reminder.didCancel(utterance)
      self?.guidance.didCancel(utterance)
    }
  }

  // 순우리말 ordinals 1..20 (§2.5 table).
  private static let nativeOrdinals: [String] = [
    "하나", "둘", "셋", "넷", "다섯", "여섯", "일곱", "여덟", "아홉", "열",
    "열하나", "열둘", "열셋", "열넷", "열다섯", "열여섯", "열일곱", "열여덟", "열아홉", "스물",
  ]

  private static func ordinal(_ count: Int) -> String {
    if count >= 1, count <= nativeOrdinals.count { return nativeOrdinals[count - 1] }
    return sinoKorean(count) // Sino-Korean numeric fallback for > 20
  }

  // Sino-Korean numeric reading of a positive integer (e.g. 21 -> "이십일", 100 -> "백").
  static func sinoKorean(_ value: Int) -> String {
    if value <= 0 { return "" }
    if value < 10 { return sinoDigit(value) }
    let digits = ["", "일", "이", "삼", "사", "오", "육", "칠", "팔", "구"]
    let units = ["", "십", "백", "천"]
    let bigUnits = ["", "만", "억"]
    var remaining = value
    var groups: [Int] = []          // base-10000 groups, least-significant first
    while remaining > 0 {
      groups.append(remaining % 10000)
      remaining /= 10000
    }
    var result = ""
    // Build from most-significant group down.
    for i in stride(from: groups.count - 1, through: 0, by: -1) {
      let group = groups[i]
      if group == 0 { continue }
      var groupStr = ""
      var g = group
      var unitIndex = 0
      var localDigits: [(Int, Int)] = []
      while g > 0 {
        localDigits.append((g % 10, unitIndex))
        g /= 10
        unitIndex += 1
      }
      for (digit, uIdx) in localDigits.reversed() {
        if digit == 0 { continue }
        // Drop the leading "일" before 십/백/천 (e.g. 10 -> "십", not "일십").
        if digit == 1, uIdx >= 1 {
          groupStr += units[uIdx]
        } else {
          groupStr += digits[digit] + units[uIdx]
        }
      }
      result += groupStr + bigUnits[i]
    }
    return result
  }

  private static func sinoDigit(_ d: Int) -> String {
    ["영", "일", "이", "삼", "사", "오", "육", "칠", "팔", "구"][d]
  }
}

// MARK: - AssetLoader

/// Resolves a rendered WAV asset key (e.g. "tick_active", "inhale") to a bundle URL. Returns nil
/// when absent so callers can silently skip (non-fatal, §2.7).
private enum AssetLoader {
  static func url(for name: String) -> URL? {
    guard !name.isEmpty else { return nil }
    let key = FlutterDartProject.lookupKey(forAsset: "assets/audio/rendered/\(name).wav")
    return Bundle.main.url(forResource: key, withExtension: nil)
  }
}
