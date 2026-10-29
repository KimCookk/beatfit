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

/// Decoded plan phase. `displayLabel` is an OPAQUE string the engine only echoes back into
/// snapshots — it is never a branch key (CR-1.3).
private struct PlanPhase {
  let type: PhaseType
  let durationSeconds: Int
  let breathingCue: BreathingCue
  let metronomeTickSource: String
  let displayLabel: String
  let completesRep: Bool
}

private struct SessionPlan {
  let phases: [PlanPhase]
  let reminderEnabled: Bool
  let reminderVoiceText: String?
  let breathingCueEnabled: Bool
  let countdownSeconds: Int
  let isPreview: Bool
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
}

struct DecodedPlan: Equatable {
  let beatIntervalMs: Int
  let countdownSeconds: Int
  let transitionMs: Int
  let phases: [WorkoutPhase]
  let breathingCueEnabled: Bool
  let reminderEnabled: Bool
  let reminderVoiceText: String?
  let isPreview: Bool
}

/// Associated value = offending wire key, e.g. .invalid("beatIntervalSeconds").
enum PlanRejection: Error, Equatable { case missing(String), invalid(String) }

enum StartStage: Equatable {
  case reminder
  case transition(TransitionType, durationMs: Int)
  case countdown(seconds: Int)
}

/// All times are DispatchTime uptime nanoseconds.
/// Beat-less segments (transition, reminder cap): beats == 0 and intervalNs == endNs − startNs
/// (never 0: transitionMs ≥ 200 and capMs ≥ 3000 after validation). Beat segments: intervalNs > 0.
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
    if reminderPresent { s.append(.reminder) }              // duration = speech, capped (§3.3)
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
  private static func nextDeadline(segment: Segment, cursor: ClockCursor) -> UInt64 {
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
          completesRep: try bool(raw, "completesRep") ?? false))
      }

      let countdown = try integral(map, "countdownSeconds") ?? 0
      guard countdown >= 0 else { throw PlanRejection.invalid("countdownSeconds") }

      let transitionSeconds = try number(map, "transitionIntervalSeconds") ?? 1.0
      guard transitionSeconds.isFinite, transitionSeconds > 0 else {
        throw PlanRejection.invalid("transitionIntervalSeconds")
      }
      let transitionMs = Int((min(3.0, max(0.2, transitionSeconds)) * 1000).rounded())

      return .success(DecodedPlan(
        beatIntervalMs: beatIntervalMs,
        countdownSeconds: Int(min(60.0, countdown)),
        transitionMs: transitionMs,
        phases: phases,
        breathingCueEnabled: try bool(map, "breathingCueEnabled") ?? true,
        reminderEnabled: try bool(map, "reminderEnabled") ?? false,
        reminderVoiceText: try string(map, "reminderVoiceText"),
        isPreview: try bool(map, "isPreview") ?? false))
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

  /// Must be a Boolean NSNumber (Swift Bool / Flutter bool); numbers 0/1 are rejected.
  private static func bool(_ map: [String: Any], _ key: String) throws -> Bool? {
    guard let value = present(map[key]) else { return nil }
    guard let n = value as? NSNumber, isBoolean(n) else { throw PlanRejection.invalid(key) }
    return n.boolValue
  }
}

// MARK: - WorkoutEngine (generic executor + single source of truth, §2.1)

/// The ONLY caller of `emit()`. Holds the decoded phase list and owns every state transition.
/// Contains ZERO exercise identifiers (AC-NFR-2.1/3.1); phase advance comes ONLY from the
/// PhaseClock, never from an audio/speech completion callback (AC-NFR-1.1).
private final class WorkoutEngine: NSObject, FlutterStreamHandler {
  private let session = AVAudioSession.sharedInstance()

  // Collaborators.
  private lazy var clock = PhaseClock(
    onTick: { [weak self] in self?.handleClockTick() },
    onElapse: { [weak self] in self?.handlePhaseElapsed() })
  private let metronome = MetronomePlayer()
  private let cuePlayer = BreathingCuePlayer()
  private let voice = VoiceGuide()

  // Event sink + snapshot fields.
  private var sink: FlutterEventSink?
  private var state: SessionState = .idle
  private var repCount = 0
  private var isPreview = false
  private var message: String?

  // Decoded plan.
  private var phases: [PlanPhase] = []
  private var currentPhaseIndex = 0
  private var breathingCueEnabled = false
  private var countdownSeconds = 0
  private var reminderEnabled = false
  private var reminderVoiceText: String?

  // Countdown bookkeeping.
  private var countdownRemaining = 0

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
    sink = events; emit(); return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? { sink = nil; return nil }

  // MARK: Settings (§4.3 — five-field config; old keys discarded on read)

  private func validatedSettings(_ values: [String: Any]) -> [String: Any] {
    func clampInt(_ key: String, _ fallback: Int, _ lower: Int, _ upper: Int) -> Int {
      min(upper, max(lower, (values[key] as? NSNumber)?.intValue ?? fallback))
    }
    return [
      "exerciseId": values["exerciseId"] as? String ?? "chestPress",
      "firstPhaseDuration": clampInt("firstPhaseDuration", 2, 1, 10),
      "secondPhaseDuration": clampInt("secondPhaseDuration", 3, 1, 15),
      "reminderEnabled": values["reminderEnabled"] as? Bool ?? false,
      "breathingCueEnabled": values["breathingCueEnabled"] as? Bool ?? true,
    ]
  }

  func loadSettings() -> [String: Any] {
    validatedSettings(UserDefaults.standard.dictionary(forKey: "workoutConfig") ?? [:])
  }

  func saveSettings(_ values: [String: Any]) {
    UserDefaults.standard.set(validatedSettings(values), forKey: "workoutConfig")
  }

  // MARK: Control surface (§1.4)

  /// Decode {plan: <map>}, defensively validate (§2.8), activate the session + keep-alive, and
  /// begin the start sequence (reminder → countdown → phase 0).
  func start(_ arguments: [String: Any]) throws {
    stopEverything(emitState: false)
    guard let planMap = arguments["plan"] as? [String: Any] else {
      fail("운동 정보를 불러오지 못했어요. 다시 시작해주세요."); return
    }
    guard let plan = decodePlan(planMap) else {
      fail("운동 정보를 불러오지 못했어요. 다시 시작해주세요."); return
    }
    // ko-KR voice guard replaces the old en-US guard (NFR-10). Runs BEFORE activate() so a failed
    // start never leaves the session active.
    guard voice.hasKoreanVoice else {
      fail("기기 설정에서 한국어 음성 데이터를 확인해주세요."); return
    }

    phases = plan.phases
    breathingCueEnabled = plan.breathingCueEnabled
    countdownSeconds = plan.isPreview ? 0 : plan.countdownSeconds
    reminderEnabled = plan.reminderEnabled
    reminderVoiceText = plan.isPreview ? nil : plan.reminderVoiceText
    isPreview = plan.isPreview
    repCount = 0
    currentPhaseIndex = 0
    message = nil

    do {
      try activate()
    } catch {
      fail("오디오를 준비하지 못했어요. 다시 시작해주세요."); return
    }
    // Keep-alive must be playing before the clock is armed (§2.2).
    do {
      try clock.startKeepAlive(session: session)
    } catch {
      fail("백그라운드 재생을 준비하지 못했어요."); return
    }

    // Reminder Voice (once, pre-countdown) — suppressed in preview and when text is nil (§2.5).
    if reminderEnabled, let text = reminderVoiceText, !isPreview {
      state = .reminder
      emit()
      voice.speakReminder(text)
    }
    beginCountdown()
  }

  /// Countdown "삼, 이, 일" every start regardless of reminder (suppressed only in preview).
  private func beginCountdown() {
    guard countdownSeconds > 0 else { enterPhase(0); return }
    state = .countdown
    countdownRemaining = countdownSeconds
    emit()
    voice.speakCountdownNumber(countdownRemaining)
    clock.armCountdownSecond()
  }

  private func handleCountdownTick() {
    countdownRemaining -= 1
    if countdownRemaining <= 0 {
      enterPhase(0)
      return
    }
    emit()
    voice.speakCountdownNumber(countdownRemaining)
    clock.armCountdownSecond()
  }

  // MARK: Per-phase execution (§2.1, FR-10)

  private func enterPhase(_ index: Int) {
    guard index >= 0, index < phases.count else { stop(); return }
    currentPhaseIndex = index
    let phase = phases[index]
    state = runningState(forPhaseAt: index)
    emit()

    // Breathing Cue: fire-and-forget at phase entry; never part of time math (§2.4).
    if breathingCueEnabled, phase.breathingCue != .hold, phase.breathingCue != .none {
      cuePlayer.fire(phase.breathingCue)
    }
    // Metronome ticks once per second for the phase duration, driven by the clock anchor (§2.3).
    metronome.start(tickSource: phase.metronomeTickSource, durationSeconds: phase.durationSeconds)
    // Arm the clock — the SINGLE driver of phase advance.
    clock.armPhase(durationSeconds: phase.durationSeconds)
  }

  /// In-phase running state derived from the phase's POSITION only (§1.3 layer b). No exercise
  /// knowledge: a breathingPreparation type maps to breathingPreparation, else the Nth non-prep
  /// phase maps to first/second by order.
  private func runningState(forPhaseAt index: Int) -> SessionState {
    if phases[index].type == .breathingPreparation { return .breathingPreparation }
    var nonPrepOrdinal = 0
    for i in 0...index where phases[i].type != .breathingPreparation {
      nonPrepOrdinal += 1
    }
    return nonPrepOrdinal <= 1 ? .firstPhase : .secondPhase
  }

  /// Clock elapse handler — the ONLY place a phase advances (AC-NFR-1.1).
  private func handlePhaseElapsed() {
    metronome.stop()
    let finished = phases[currentPhaseIndex]

    if isPreview {
      // Preview runs phases[0..n-1] exactly once; ignore completesRep; auto-stop on the last.
      let next = currentPhaseIndex + 1
      if next >= phases.count {
        stop()
      } else {
        enterPhase(next)
      }
      return
    }

    // 5a: rep completion (increment once, emit exactly one repCompleted, then speak the ordinal).
    if finished.completesRep {
      repCount += 1
      state = .repCompleted
      emit(currentPhaseLabelOverride: finished.displayLabel, durationOverride: 0, remainingOverride: 0)
      voice.speakRepCount(repCount)
    }
    // 5b: immediately advance to the next phase (or loop to phase 0) and emit its entry snapshot.
    let next = (currentPhaseIndex + 1) % phases.count
    enterPhase(next)
  }

  /// Per-second clock tick while a phase counts down. Re-emits fresh `remaining` and re-asserts
  /// the keep-alive watchdog (§2.2).
  private func handleClockTick() {
    clock.assertKeepAlive(session: session) { [weak self] in
      self?.fail("백그라운드 재생을 준비하지 못했어요.")
    }
    if state == .countdown {
      handleCountdownTick()
    } else {
      emit()
    }
  }

  // MARK: pause / resume / stop (§1.4, CR-5.3 freeze-and-continue)

  func pause() {
    switch state {
    case .countdown, .breathingPreparation, .firstPhase, .secondPhase, .repCompleted:
      break
    default:
      return // no-op (reminder / idle / paused / stopped / completed / error / unsupported)
    }
    clock.freeze()
    clock.stopKeepAlive()
    metronome.stop()
    cuePlayer.stopAll()
    voice.stopSpeaking()
    if active { try? session.setActive(false, options: [.notifyOthersOnDeactivation]) }
    active = false
    state = .paused
    emit()
  }

  func resume() throws {
    guard state == .paused else { return } // only legal resume (CR-5.3 guard table)
    do {
      try activate()
      try clock.startKeepAlive(session: session) // restart keep-alive BEFORE re-arming (finding #6)
    } catch {
      fail("오디오를 재개하지 못했어요."); return
    }
    // Restore the exact frozen remainder — no 3s re-countdown, no re-fired Cue (CR-5.3).
    if clock.wasCountdown {
      // Countdown resumes the exact frozen second the engine still holds (e.g. "2" -> "2","1").
      state = .countdown
      emit()
      voice.speakCountdownNumber(countdownRemaining)
      clock.resumeCountdownSecond()
    } else {
      guard let frozen = clock.frozenRemaining, frozen > 0 else { stop(); return }
      state = runningState(forPhaseAt: currentPhaseIndex)
      emit()
      // Metronome fires a tick immediately then once/second (finding #7); Cue is NOT re-fired.
      metronome.start(tickSource: phases[currentPhaseIndex].metronomeTickSource,
        durationSeconds: frozen)
      clock.resumePhase()
    }
  }

  func stop() {
    stopEverything(emitState: true)
  }

  func fail(_ text: String) {
    clock.cancel()
    clock.stopKeepAlive()
    metronome.stop()
    cuePlayer.stopAll()
    voice.stopSpeaking()
    if active { try? session.setActive(false, options: [.notifyOthersOnDeactivation]) }
    active = false
    state = .error
    message = text
    emit()
  }

  /// Immediate, total teardown valid from ANY state (CR-5.2). `emitState` false during start's
  /// pre-clean so we don't flash a stopped snapshot before the new session begins.
  private func stopEverything(emitState: Bool) {
    clock.cancel()
    clock.stopKeepAlive()
    metronome.stop()
    cuePlayer.stopAll()
    voice.stopSpeaking()
    if active { try? session.setActive(false, options: [.notifyOthersOnDeactivation]) }
    active = false
    if emitState {
      state = .stopped
      isPreview = false
      message = nil
      emit()
    }
  }

  // MARK: Session activation

  private var active = false

  private func activate() throws {
    try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
    try session.setActive(true)
    active = true
  }

  // MARK: Plan decode + validation (§2.8)

  private func decodePlan(_ map: [String: Any]) -> SessionPlan? {
    guard let rawPhases = map["phases"] as? [[String: Any]], !rawPhases.isEmpty else { return nil }
    var decoded: [PlanPhase] = []
    for raw in rawPhases {
      // type default active; unknown -> active (forward-compat).
      let type = PhaseType(rawValue: raw["type"] as? String ?? "active") ?? .active
      // duration clamp to defensive OUTER bound 1..60 (Dart owns the real bounds; this never fires).
      let duration = min(60, max(1, (raw["durationSeconds"] as? NSNumber)?.intValue ?? 1))
      let cue = BreathingCue(rawValue: raw["breathingCue"] as? String ?? "none") ?? .none
      let tickSource = raw["metronomeTickSource"] as? String ?? ""
      let label = raw["displayLabel"] as? String ?? ""
      let completesRep = raw["completesRep"] as? Bool ?? false
      decoded.append(PlanPhase(type: type, durationSeconds: duration, breathingCue: cue,
        metronomeTickSource: tickSource, displayLabel: label, completesRep: completesRep))
    }
    let countdown = min(30, max(0, (map["countdownSeconds"] as? NSNumber)?.intValue ?? 0))
    return SessionPlan(
      phases: decoded,
      reminderEnabled: map["reminderEnabled"] as? Bool ?? false,
      reminderVoiceText: map["reminderVoiceText"] as? String,
      breathingCueEnabled: map["breathingCueEnabled"] as? Bool ?? false,
      countdownSeconds: countdown,
      isPreview: map["isPreview"] as? Bool ?? false)
  }

  // MARK: Emit (the only producer of SessionSnapshot)

  private func emit(currentPhaseLabelOverride: String? = nil,
    durationOverride: Int? = nil, remainingOverride: Int? = nil) {
    var values: [String: Any] = [
      "state": state.rawValue,
      "repCount": repCount,
      "isPreview": isPreview,
    ]

    // Phase-related fields depend on the current state.
    switch state {
    case .countdown:
      values["remainingSecondsInPhase"] = countdownRemaining
      values["phaseDurationSeconds"] = countdownSeconds
      values["currentPhaseType"] = NSNull()
      values["currentPhaseLabel"] = ""
    case .breathingPreparation, .firstPhase, .secondPhase, .paused, .repCompleted:
      if phases.indices.contains(currentPhaseIndex) {
        let phase = phases[currentPhaseIndex]
        values["currentPhaseType"] = phase.type.rawValue
        values["currentPhaseLabel"] = currentPhaseLabelOverride ?? phase.displayLabel
        values["phaseDurationSeconds"] = durationOverride ?? phase.durationSeconds
        values["remainingSecondsInPhase"] = remainingOverride ?? clock.remaining
      }
    default:
      break
    }
    if let message { values["message"] = message }
    sink?(values)
    updateNowPlaying()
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

// MARK: - PhaseClock (§2.2) — time axis that survives backgrounding

/// A wall-clock-anchored DispatchSourceTimer on a dedicated serial queue, PLUS a continuously
/// playing near-silent keep-alive stream that holds the process alive in the background under
/// UIBackgroundModes:[audio]. The clock is the single driver of phase advance; audio FOLLOWS it.
private final class PhaseClock {
  private let queue = DispatchQueue(label: "rep_breath.phaseclock")
  private var timer: DispatchSourceTimer?
  private let onTick: () -> Void      // per-second tick (on main)
  private let onElapse: () -> Void    // phase/countdown fully elapsed (on main)

  // Wall-clock anchor: a phase/second of length `phaseDuration` started at `anchor`.
  private var anchor = Date()
  private var phaseDuration = 0        // seconds remaining to run from the anchor
  private var secondsElapsed = 0

  // Frozen state for pause/resume.
  private(set) var frozenRemaining: Int?
  private(set) var wasCountdown = false
  private var isCountdownSecond = false

  // Keep-alive.
  private var keepAlive: AVAudioPlayer?

  init(onTick: @escaping () -> Void, onElapse: @escaping () -> Void) {
    self.onTick = onTick
    self.onElapse = onElapse
  }

  /// Seconds remaining in the current phase (integer, anchor-corrected).
  var remaining: Int {
    max(0, phaseDuration - secondsElapsed)
  }

  // MARK: Arming

  /// Arm a full phase for `durationSeconds`; fires a per-second tick, elapses at the end.
  func armPhase(durationSeconds: Int) {
    wasCountdown = false
    isCountdownSecond = false
    arm(duration: durationSeconds)
  }

  /// Countdown ticks one second at a time; the engine re-arms per second.
  func armCountdownSecond() {
    wasCountdown = true
    isCountdownSecond = true
    arm(duration: 1)
  }

  private func arm(duration: Int) {
    cancelTimer()
    phaseDuration = duration
    secondsElapsed = 0
    anchor = Date()
    scheduleTimer()
  }

  private func scheduleTimer() {
    let t = DispatchSource.makeTimerSource(queue: queue)
    // Fire every second; the handler corrects to the wall-clock anchor so coalesced/delayed fires
    // do not drift.
    t.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(50))
    t.setEventHandler { [weak self] in self?.fire() }
    timer = t
    t.resume()
  }

  private func fire() {
    // Correct to real elapsed time against the stored wall-clock anchor (§2.2).
    let elapsed = Int(Date().timeIntervalSince(anchor).rounded(.down))
    secondsElapsed = max(secondsElapsed + 1, min(elapsed, phaseDuration))
    let done = secondsElapsed >= phaseDuration
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      if self.isCountdownSecond {
        // Countdown: the engine's per-second tick handles decrement + re-arm; stop this timer.
        self.cancelTimer()
        self.onTick()
      } else {
        self.onTick()
        if done {
          self.cancelTimer()
          self.onElapse()
        }
      }
    }
  }

  // MARK: Freeze / resume

  func freeze() {
    frozenRemaining = remaining
    cancelTimer()
  }

  func resumePhase() {
    guard let frozen = frozenRemaining else { return }
    frozenRemaining = nil
    armPhase(durationSeconds: frozen)
  }

  func resumeCountdownSecond() {
    frozenRemaining = nil
    armCountdownSecond()
  }

  func cancel() {
    cancelTimer()
    frozenRemaining = nil
    wasCountdown = false
  }

  private func cancelTimer() {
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

// MARK: - MetronomePlayer (§2.3)

/// Ticks once per second against the phase. A tick fires immediately at phase entry (coincident
/// with the Cue, t=0), then once per second — exactly N ticks for an uninterrupted N-second phase.
/// Driven by its own timer seeded at phase entry; NEVER advances state. Missing tick asset is a
/// non-fatal silent skip (§2.7).
private final class MetronomePlayer {
  private var player: AVAudioPlayer?
  private var timer: DispatchSourceTimer?
  private var ticksRemaining = 0
  private var currentSource = ""

  func start(tickSource: String, durationSeconds: Int) {
    stop()
    guard durationSeconds > 0 else { return }
    currentSource = tickSource
    ticksRemaining = durationSeconds
    tickOnce() // t=0
    ticksRemaining -= 1
    guard ticksRemaining > 0 else { return }
    let t = DispatchSource.makeTimerSource(queue: .main)
    t.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(50))
    t.setEventHandler { [weak self] in
      guard let self else { return }
      guard self.ticksRemaining > 0 else { self.stop(); return }
      self.tickOnce()
      self.ticksRemaining -= 1
    }
    timer = t
    t.resume()
  }

  func stop() {
    timer?.cancel()
    timer = nil
    player?.stop()
    player = nil
    ticksRemaining = 0
  }

  private func tickOnce() {
    guard let url = AssetLoader.url(for: currentSource) else { return } // silent skip (non-fatal)
    do {
      let p = try AVAudioPlayer(contentsOf: url)
      p.prepareToPlay()
      p.play()
      player = p
    } catch {
      // Non-fatal: a missing/undecodable tick must not stall timing (§2.7).
    }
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

// MARK: - VoiceGuide (§2.5, NFR-10)

/// Korean-only AVSpeechSynthesizer. NEVER drives state — its completion callback is unused for
/// phase advance (AC-NFR-1.1). Three roles: Reminder, Countdown, Rep Count. English utterances are
/// fully removed (NFR-10.1).
private final class VoiceGuide {
  private let speech = AVSpeechSynthesizer()

  var hasKoreanVoice: Bool { AVSpeechSynthesisVoice(language: "ko-KR") != nil }

  /// Reminder Voice — spoken once before the countdown.
  func speakReminder(_ text: String) {
    speak(text, rate: 0.5)
  }

  /// Countdown Voice — Sino-Korean digit per second ("삼", "이", "일").
  func speakCountdownNumber(_ n: Int) {
    speak(VoiceGuide.sinoKorean(n), rate: 0.5)
  }

  /// Rep Count Voice — spoken at REP COMPLETION using 순우리말 ordinals 1..20, then Sino fallback.
  func speakRepCount(_ count: Int) {
    speak(VoiceGuide.ordinal(count), rate: 0.5)
  }

  func stopSpeaking() {
    speech.stopSpeaking(at: .immediate)
  }

  private func speak(_ text: String, rate: Float) {
    guard !text.isEmpty else { return }
    speech.stopSpeaking(at: .immediate)
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = AVSpeechSynthesisVoice(language: "ko-KR")
    utterance.rate = rate
    utterance.volume = 1
    speech.speak(utterance)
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
