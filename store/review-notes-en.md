# App Review Notes (English draft, v1.0.0)

Paste the text below into App Store Connect > App Review Information > Notes.
Lines marked [TODO] must be filled in before submitting.

---

Thank you for reviewing BeatFit.

1. Screen recording
A screen recording captured on a physical iPhone running the latest iOS is attached to my reply in the Resolution Center.
It starts from launching the app and shows: choosing an exercise, adjusting the rhythm, starting a session (countdown, then beats), pausing and resuming, the running cadence mode with its stopwatch, and audio continuing with the screen locked.
The app has no account registration, login, account deletion, user-generated content, or paid content, so none of those flows exist to record.

2. Purpose and target audience
BeatFit is a tempo and breathing guide for strength training and running. People who lift weights often rush repetitions or forget when to breathe. BeatFit plays beats and breathing sounds so the user can keep a steady speed by ear without looking at the screen. For running, it plays a beat at a chosen cadence (160-180 steps per minute). It is intended for general fitness users in South Korea, such as gym-goers and runners. It does not count real repetitions, track workouts, or give medical advice.

3. How to use the main features (no login required)
- No account, sign-up, or demo credentials are needed. Open the app and choose an exercise.
- Tap the start button. After the countdown, beats and breathing sounds play. A repetition counter is shown on screen.
- Sound is required to review the app. Please turn the ringer on and raise the volume.
- For Running, choose a cadence and start. A stopwatch runs while the beat plays.
- Audio keeps playing when the screen is locked (Background Modes: Audio).

4. External services, tools, and platforms
None. The app works fully offline and sends no data over the network. It uses no authentication service, payment processor, analytics, advertising, crash reporting, or AI service.
It only uses Apple system frameworks on the device: AVFoundation (audio playback) and AVSpeechSynthesizer (on-device speech for the countdown, repetition count, and form tips). Settings are stored locally on the device with UserDefaults.

5. Regional differences
The app is available only on the South Korea App Store and is in Korean only (screen text and spoken guidance). There are no regional differences in features or content within that storefront. The spoken guidance uses the iOS Korean (ko-KR) voice. Please review on a device that has a Korean voice installed (Settings > Accessibility > Spoken Content > Voices > Korean), so the spoken guidance can be heard.
Reviewer tip: the start button on the settings screen is labeled "운동 시작" (Start workout).

6. Regulated industry or protected third-party material
Not applicable. The app is not in a regulated industry. All audio was created for this app.
