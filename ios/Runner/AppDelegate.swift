import Flutter
import UIKit
import AVFoundation
import MediaPlayer

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let workout = RepAudio()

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
      guard let self else { result(FlutterError(code: "audio", message: "Audio unavailable", details: nil)); return }
      do {
        switch call.method {
        case "loadSettings": result(self.workout.loadSettings())
        case "saveSettings":
          self.workout.saveSettings(call.arguments as? [String: Any] ?? [:]); result(nil)
        case "start":
          try self.workout.start(call.arguments as? [String: Any] ?? [:]); result(nil)
        case "pause": self.workout.pause(); result(nil)
        case "resume": try self.workout.resume(); result(nil)
        case "stop": self.workout.stop(); result(nil)
        default: result(FlutterMethodNotImplemented)
        }
      } catch {
        self.workout.fail("오디오를 준비하지 못했어요. 다시 시작해주세요.")
        result(FlutterError(code: "audio", message: error.localizedDescription, details: nil))
      }
    }
    FlutterEventChannel(name: "rep_breath/events", binaryMessenger: messenger)
      .setStreamHandler(workout)
  }
}

/// Native audio completion drives phases while Flutter is suspended in the background.
private final class RepAudio: NSObject, FlutterStreamHandler, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
  // Short silent pause inserted ONLY after the reminder-mode guidance utterance and before
  // the preparation countdown, so the guidance → "3,2,1" transition doesn't feel rushed.
  // Reminder mode only; preparation-mode timing is unaffected. Tunable here.
  private static let guidanceGapSeconds = 1.0
  private let session = AVAudioSession.sharedInstance()
  private let speech = AVSpeechSynthesizer()
  private var player: AVAudioPlayer?
  private var sink: FlutterEventSink?
  private var status = "idle"
  private var preview = false
  private var message: String?
  private var settings: [String: Any] = [:]
  private var remaining = 0
  private var phase = 0
  private var number = 1
  private var totalCount = 0
  private var cycleCounted = false
  private var currentPhase = ""
  private var observers: [NSObjectProtocol] = []
  private var active = false
  private var isPlayingTick = false
  private var hasCountdown = false
  private var isStartingGap = false
  private var phaseSeconds = 0.0
  // Remembers the phase interrupted by pause so resume can restore it exactly.
  private var pausedInPreparation = false
  private var pausedRemaining = 0
  // Reminder-mode guidance stage. Resolved only when mode == reminder && !preview.
  private var guidance: String?
  private var guidanceCompletion: (() -> Void)?

  override init() {
    super.init()
    speech.delegate = self
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
      object: session, queue: .main) { [weak self] note in
        guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          type == AVAudioSession.InterruptionType.began.rawValue else { return }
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

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events; emit(); return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? { sink = nil; return nil }

  // Storage dict(UserDefaults): 반초 키. wire 키로 들어온 값을 ...Half로 매핑하며 clamp.
  private func validatedForStorage(_ values: [String: Any]) -> [String: Any] {
    func read(_ key: String, _ fallback: Int, _ lower: Int, _ upper: Int) -> Int {
      min(upper, max(lower, (values[key] as? NSNumber)?.intValue ?? fallback))
    }
    return ["preparation": read("preparation", 5, 0, 30),
      "contractionHalf": read("contraction", 2, 2, 10),
      "releaseHalf": read("release", 6, 2, 16),
      "contractionFirst": values["contractionFirst"] as? Bool ?? true,
      "mode": values["mode"] as? String ?? "preparation",
      "exerciseId": values["exerciseId"] as? String ?? "ex1"]
  }

  // Channel-return dict: wire 키, 값=반초. Dart fromMap('contraction')이 읽는 키로 되돌림.
  func loadSettings() -> [String: Any] {
    let s = validatedForStorage(UserDefaults.standard.dictionary(forKey: "workoutSettings") ?? [:])
    return ["preparation": s["preparation"]!,
      "contraction": s["contractionHalf"]!,
      "release": s["releaseHalf"]!,
      "contractionFirst": s["contractionFirst"]!,
      "mode": s["mode"]!,
      "exerciseId": s["exerciseId"]!]
  }

  func saveSettings(_ values: [String: Any]) {
    UserDefaults.standard.set(validatedForStorage(values), forKey: "workoutSettings")
  }

  func start(_ values: [String: Any]) throws {
    stopAudio()
    settings = validatedForStorage(values)
    preview = values["preview"] as? Bool ?? false
    // mode/guidance are read from the raw values (validatedForStorage strips guidance).
    let mode = values["mode"] as? String ?? "preparation"
    guidance = (mode == "reminder" && !preview)
      ? (values["guidance"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      : nil
    number = 1; phase = 0; totalCount = 0; cycleCounted = false; message = nil
    // Both voice guards run BEFORE try activate() — no session left active on a failed start.
    guard AVSpeechSynthesisVoice(language: "en-US") != nil else {
      fail("기기 설정에서 영어 음성 데이터를 확인해주세요."); return
    }
    if guidance != nil, AVSpeechSynthesisVoice(language: "ko-KR") == nil {
      fail("기기 설정에서 한국어 음성 데이터를 확인해주세요."); return
    }
    try activate()
    if let phrase = guidance {
      playGuidance(phrase) { [weak self] in
        guard let self else { return }
        // guidance is only resolved when !preview, so prepare takes the real count.
        self.prepare(self.settings["preparation"] as! Int)
      }
    } else {
      prepare(preview ? 0 : settings["preparation"] as! Int)
    }
  }

  private func playGuidance(_ phrase: String, then: @escaping () -> Void) {
    currentPhase = "guidance"
    status = "preparing"          // reuse preparing status; no new WorkoutStatus
    remaining = 0
    phaseSeconds = 0.0
    guidanceCompletion = then
    emit()
    speakKorean(phrase)
  }

  private func speakKorean(_ text: String) {
    speech.stopSpeaking(at: .immediate)
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = AVSpeechSynthesisVoice(language: "ko-KR")
    utterance.rate = 0.5
    utterance.volume = 1
    speech.speak(utterance)
  }

  // Only the guidance utterance chains a completion; number utterances no-op here
  // because guidanceCompletion is already nil (and currentPhase/status differ).
  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
    didFinish utterance: AVSpeechUtterance) {
    let completion = guidanceCompletion
    guidanceCompletion = nil
    if completion != nil, currentPhase == "guidance", status == "preparing" {
      // Insert the short silent gap before the preparation countdown. Still in the
      // "guidance"/"preparing" window; a pause during the gap flips status to
      // "paused" so the delayed block no-ops and resume falls back to the standard
      // 3s countdown — consistent with the mid-guidance pause rule.
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.guidanceGapSeconds) { [weak self] in
        guard let self, self.currentPhase == "guidance", self.status == "preparing" else { return }
        completion?()
      }
    }
  }

  private func activate() throws {
    try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
    try session.setActive(true)
    active = true
  }

  private func prepare(_ seconds: Int) {
    hasCountdown = seconds > 0
    isStartingGap = false
    phaseSeconds = 0.0                 // [R3] 준비/재개 카운트다운: fill 꺼짐
    remaining = seconds; currentPhase = "preparation"; status = "preparing"; emit(); tick()
  }

  private func tick() {
    if remaining == 0 {
      if hasCountdown {
        // Keep native audio active during the silent second in the background.
        isPlayingTick = false
        isStartingGap = true
        currentPhase = "starting"
        remaining = 1
        speech.stopSpeaking(at: .immediate)
        emit()
        playAsset(name: "start_gap")
      } else {
        status = "running"; playPhase()
      }
      return
    }
    emit()
    speak(String(remaining), volume: 0.8)
    isPlayingTick = true
    playAsset(name: remaining == 1 ? "preparation_start" : "preparation_tick")
  }

  private func playPhase() {
    isPlayingTick = false
    let contraction = (phase == 0) == (settings["contractionFirst"] as! Bool)
    currentPhase = contraction ? "contraction" : "release"
    if contraction {
      if !cycleCounted { totalCount += 1; cycleCounted = true }
      speak(["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"][number - 1])
    }
    let half = settings[contraction ? "contractionHalf" : "releaseHalf"] as! Int
    phaseSeconds = Double(half) / 2.0  // [R3]
    emit()
    playAsset(name: "\(contraction ? "contraction" : "release")_\(half)")
  }

  private func speak(_ text: String, volume: Float = 1) {
    speech.stopSpeaking(at: .immediate)
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
    utterance.rate = 0.52
    utterance.volume = volume
    speech.speak(utterance)
  }

  private func playAsset(name: String) {
    guard status == "preparing" || status == "running" else { return }
    let key = FlutterDartProject.lookupKey(forAsset: "assets/audio/rendered/\(name).wav")
    guard let url = Bundle.main.url(forResource: key, withExtension: nil) else {
      fail("안내 소리를 찾지 못했어요. 앱을 다시 설치해주세요."); return
    }
    do {
      player = try AVAudioPlayer(contentsOf: url)
      player?.delegate = self
      player?.prepareToPlay()
      guard player?.play() == true else {
        fail("소리를 재생하지 못했어요. 다시 시작해주세요."); return
      }
    } catch { fail("소리를 준비하지 못했어요. 다시 시작해주세요.") }
  }

  func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
    guard finished === player, status == "running" || status == "preparing" else { return }
    guard flag else { fail("소리 재생이 중단됐어요. 다시 시작해주세요."); return }
    if isStartingGap {
      isStartingGap = false
      remaining = 0
      status = "running"
      playPhase()
    }
    else if isPlayingTick { remaining -= 1; tick() }
    else if phase == 0 { phase = 1; playPhase() }
    else if preview { stop() }
    else { number = number % 10 + 1; phase = 0; cycleCounted = false; playPhase() }
  }

  func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    fail("소리를 읽지 못했어요. 다시 시작해주세요.")
  }

  func pause() {
    guard status == "running" || status == "preparing" else { return }
    // Preserve the preparation countdown's remaining seconds so resume continues
    // from where it stopped instead of restarting at a fixed value. The silent
    // starting gap is treated as "about to run", not part of the countdown.
    pausedInPreparation = currentPhase == "preparation" && remaining > 0
    pausedRemaining = remaining
    stopAudio()
    phase = 0 // Same numbered cycle, no duplicate increment after replay.
    status = "paused"; emit()
  }

  func resume() throws {
    guard status == "paused" else { return }
    try activate()
    // Preparation resumes from its saved remaining seconds; a mid-exercise pause
    // prefixes a fixed 3-second preparation countdown before replaying the same
    // numbered cycle so the user can re-settle their breath.
    if pausedInPreparation {
      prepare(pausedRemaining)
    } else {
      prepare(3)
    }
  }

  func stop() {
    stopAudio(); status = "idle"; preview = false; message = nil; emit()
  }

  private func stopAudio() {
    player?.delegate = nil; player?.stop(); player = nil
    speech.stopSpeaking(at: .immediate)
    guidanceCompletion = nil
    if active { try? session.setActive(false, options: [.notifyOthersOnDeactivation]) }
    active = false
  }

  func fail(_ text: String) {
    stopAudio(); status = "error"; message = text; emit()
  }

  private func emit() {
    var values: [String: Any] = ["status": status, "preview": preview,
      "count": totalCount, "phase": currentPhase, "remaining": remaining,
      "phaseSeconds": phaseSeconds]            // [R3]
    if let message { values["message"] = message }
    sink?(values)
    if status == "idle" || status == "error" {
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    } else {
      MPNowPlayingInfoCenter.default().nowPlayingInfo = [
        MPMediaItemPropertyTitle: "Rep Breath",
        MPMediaItemPropertyArtist: status == "paused" ? "일시정지" : "운동 소리 안내",
        MPNowPlayingInfoPropertyIsLiveStream: true,
        MPNowPlayingInfoPropertyPlaybackRate: status == "paused" ? 0.0 : 1.0
      ]
    }
  }

}
