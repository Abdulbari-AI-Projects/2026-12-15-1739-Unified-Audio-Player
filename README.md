# Sada (صدى) — Audiophile Personal Audio Platform

**Sada (صدى)** is an offline-first, cross-platform audiophile audio player and library platform designed first for **Windows** and **Android** (with full **Linux** and **macOS** support built in via Flutter 3.50 + native `mpv 0.42` / `FFmpeg` + `SQLite3 FTS5`).

---

## Key Architecture & Capabilities

### 1. Personal Rating & Taste Philosophy
- **`5★ Favorite` (`F10`)**: Top rotation priority (`2.6x` shuffle weight), automatically pinned for offline playback, strongest positive Taste DNA signal (`+1.0`).
- **`4★ Loved · Overplayed` (`F9`)**: Always treated as a **strong positive taste signal (`+0.85`)**—never disliked. Applies a configurable temporal recency cooldown window (`overplayedCooldownDays`, default 14 days) in Smart Shuffle so overplayed gems rest gently and resurface fresh inside **"Ready to Rediscover"**.
- **`1★ Disliked / Auto-Excluded` (`F8`)**: Immediately skips the playing track, removes it from active queues, excludes it from normal playback/shuffle/smart playlists, and purges unpinned offline cache files, while presenting an instant **Undo** toast.

### 2. Offline-First Multi-Device CRDT Sync
Every edit, rating, playlist reorder, play event, and deletion works instantaneously offline and converges deterministically across devices:
- **Tracks & Ratings**: Field-level **LWW-Element-Map** ordered by **Hybrid Logical Clocks (HLC)** + soft tombstones + full **Conflict Audit Inspector** (`Keep Local` / `Keep Remote`).
- **Listening History**: **Grow-Only Set (G-Set)** of idempotent `PlayEvent` records aggregating combined cross-device play counts, duration, streaks, and device filters.
- **Playlists**: **OR-Set + LexoRank** fractional string ordering for conflict-free drag-and-drop track rearrangement.
- **Pluggable Cloud Backends** (credentials stored encrypted in `SecureVault` using Windows DPAPI / AES-256-GCM):
  - **Cloudflare R2** (custom AWS SigV4 S3 client, designed to sync ~4.1 GB `.opus` collections comfortably within the 10 GB tier via SHA-256 deduplicated blobs).
  - **Google Drive API v3** (OAuth 2.0 PKCE + token refresh, incremental `changes.list`, and direct path resolver & scanner for folders such as `G:\My Drive\All my files Google 2\Audio\Audio_No_Music`).
  - **Local / NAS Shared Folder** sync backend for instant offline testing & LAN sync.
- **Offline Cache Manager**: Pin any track, auto-pin `5★` favorites, Wi-Fi-only unpinned stream downloads, configurable storage budget with LRU eviction, and automatic `1★` cache purging.

### 3. Audiophile Playback & Real-Time DSP Studio
Powered by `mpv_audio_kit` (`mpv 0.42` + `FFmpeg` Native Assets) and a 64-band simulated preview engine for headless UI verification:
- **Dual-Deck Crossfade** & Gapless playback (`Off` / `Weak` / `Strict`).
- **10-Band Parametric Equalizer** (`31 Hz – 16 kHz`) with 7 curated presets + preamp.
- **Loudness & Mastering**: ReplayGain (Track / Album + clipping protection), EBU R128 volume leveling (`loudnorm`), true-peak brickwall limiter (`alimiter`), speed (`0.5x–2.5x`) & pitch shifting.
- **Psychoacoustic Filters**: BS2B headphone crossfeed, dynamic silence skipper, night listening compressor, acoustic stereo widener.
- **Live Telemetry & Visualizations**: Interactive **Waveform Seekbar**, **A-B Loop** markers, timestamped **Audio Bookmarks**, **Sleep Timer** with fade-out, **Aurora Bars / Radial Pulse / Oscilloscope** visualizers, and live momentary/short-term/integrated **LUFS** readout.

### 4. Bilingual Arabic/English RTL & Tooling
- **FTS5 Tashkeel & Diacritic-Insensitive Search**: Strips Arabic harakat/tatweel and normalizes `أ/إ/آ -> ا`, `ى -> ي`, `ة -> ه`, plus Latin diacritics.
- **Synced `.lrc` Lyrics**: Automatic per-line RTL/LTR BiDi direction detection and tap-to-seek timestamps.
- **Native Ogg Opus Tag Codec**: Pure-Dart RFC 3533 / RFC 7845 `OpusTags` reader/writer supporting UTF-8 Arabic tags, `FMPS_RATING`/`RATING`, and multi-page `METADATA_BLOCK_PICTURE` cover art.
- **Library Tools**: Local & Google Drive path scanner, M3U/M3U8/XSPF/CSV/XML playlist & rating importer, SHA-256 & fuzzy codec-upgrade Duplicate Finder & history-safe Merger, batch `ffmpeg` transcoder, and JSON backup exporter.
- **Desktop Integration**: System tray controls, global hotkeys (`F8`, `F9`, `F10`, `Ctrl+K`, customizable), and compact `380×160` always-on-top Mini-Player.

---

## Development & Verification

```bash
# Install dependencies
flutter pub get

# Run static analysis
flutter analyze

# Run unit, widget UI E2E, and real native mpv playback smoke tests
flutter test

# Build split Android Release APKs
flutter build apk --release --split-per-abi

# Build Linux Release desktop bundle
flutter build linux --release

# Build Windows Release executable (on Windows)
flutter build windows --release
```
