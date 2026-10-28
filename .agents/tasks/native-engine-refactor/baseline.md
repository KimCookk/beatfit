# Native Engine Refactor — Baseline

Recorded before starting the native engine refactor (Native time-axis drives the state machine; audio follows). Setup-only snapshot; nothing was cleaned or modified.

## Git

- **Commit SHA:** `ad6c625e8fa2e79f10a0345f8082b21db1747c08`
- **Tree clean?** No. The tree has uncommitted changes (artifact/task files only, no application source):
  ```
   M .agents/tasks/ring-review.json
   M .agents/tasks/ring-review.md
  ?? .agents/tasks/i18n/
  ?? .agents/tasks/reminder-mode/review.json
  ?? .agents/tasks/reminder-mode/review.md
  ?? .agents/tasks/ring-reverse-review.json
  ?? .agents/tasks/ring-reverse-review.md
  ?? .agents/tasks/scroll-affordance-review.json
  ?? .agents/tasks/scroll-affordance-review.md
  ```
  All pending changes are under `.agents/tasks/` (workflow artifacts), not application source.

## Disk

- `df -h` on the repo path:
  ```
  Filesystem      Size    Used   Avail Capacity iused ifree %iused  Mounted on
  /dev/disk3s5   460Gi   371Gi    36Gi    92%    4.2M  375M    1%   /System/Volumes/Data
  ```
- **Free space:** ~36 GiB available (92% used).
- Note: not critically low, but the later iOS full rebuild may still want `build/` and `.dart_tool/` cleanup if space tightens. Do NOT clean now.

## Toolchain (fvm)

- `fvm flutter --version` (project pins Flutter via `.fvmrc`; never call bare `flutter`):
  ```
  Flutter 3.44.4 • channel stable
  Framework • revision ad70ec4617 (2026-06-24)
  Engine • hash 700aebeca4c0e610f109a3979ee3e71b69d666bc (revision a10d8ac38d)
  Tools • Dart 3.12.2 • DevTools 2.57.0
  ```
- fvm is available.

## iOS Simulator

- Target device UDID `8E39496F-78DB-4BF8-9592-E3A4C56417D2` confirmed present:
  ```
  iPhone 17 Pro (8E39496F-78DB-4BF8-9592-E3A4C56417D2) (Booted)
  ```
- Device exists (and is currently Booted). Not booted by this step.
