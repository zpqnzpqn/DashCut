# DashCut

[繁體中文](README.md) | **English**

[![macOS 14.0+](https://img.shields.io/badge/macOS-14.0%2B%20Sonoma-007AFF?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI%20Native-0A84FF)](https://developer.apple.com/xcode/swiftui/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**DashCut** is a native **macOS SwiftUI** all-in-one dashcam traffic violation reporting tool built for road users in Taiwan. From multi-clip merging, trimming, zero-interpolation frame capture, and license plate magnification callouts to MapKit district/precinct classification and embedded Kaohsiung City Police portal semi-automated submission, the entire workflow runs inside a single native window.

---

## Features

- **Multi-Clip Merge, Trim & 60 MB Shared Budget**
  - Drag-and-drop `.MP4` / `.MOV` / `.TS` (`.MTS` / `.M2TS` are losslessly remuxed via FFmpeg to AVFoundation-compatible `.mp4`) with automatic filename timestamp sorting.
  - Dual-handle timeline trimming, one-click mute (enabled by default), and **H.264 (default) / optional H.265** encoding: uses `libx264` / `libx265` 2-pass image-first budget control when capped at 60 MB, and switches to `VideoToolbox` hardware acceleration when uncapped.
- **Zero-Interpolation Native Frame Capture & Loupe**
  - Extracts lossless native-resolution PNGs directly from source clips via `AVAssetImageGenerator` (zero tolerance, no screen-scale resampling).
  - Frame-accurate stepping (`←` / `→`, `⇧←` / `⇧→`) and a pixel-sharp Loupe to verify license plate legibility before capturing.
- **Non-Destructive Image Editor**
  - **Click/drag-to-place license plate magnifier callout** with locked proportional source/target scaling, plus crop, red box, arrow, privacy mosaic, and optional timestamp watermark.
  - Automatically exports `< 4 MB` JPEGs while preserving lossless original PNG backups.
- **Smart Case Form & Taiwan Top 10 Violation Presets**
  - Built-in **7-day statutory deadline countdown** (Road Traffic Management and Penalty Act Art. 7-1).
  - MapKit reverse geocoding, offline **Sanmin 1st / 2nd Precinct polyline classifier** (Minzu 1st Rd 8-node boundary), and interactive **Map Pin Drop** (auto-formats `○○路○○號前` or one-click intersection conversion).
  - Built-in **Top 10 Taiwan / WoWtchout reportable violation presets** organized into 5 groups with pinned quick-apply chips.
- **One-Stop Kaohsiung Portal Submission**
  - Embedded `WKWebView` for `policemail.kcg.gov.tw` with one-click statement acceptance, semi-automated form fill, and automatic file feeding (`WKUIDelegate`). **Strictly requires manual CAPTCHA entry** and reminds users to click the Email verification link.
  - Extensible to other cities/counties via the `ReportPortalAdapter` protocol.
- **Native macOS UX & Security**
  - Automatic Light/Dark Mode sync, full guarded keyboard shortcuts, Backspace/Delete (`⌫` / `⌦`) deletion for annotations and presets, and macOS Login Keychain encryption for National ID storage.

---

## Installation & Setup

### For Humans

1. **Prerequisites**
   - **macOS 14.0+ (Sonoma)** (Apple Silicon & Intel)
   - **Xcode 16+** (Swift 6 toolchain)
   - **FFmpeg** (includes `ffprobe`):
     ```bash
     brew install ffmpeg
     ```
2. **Clone & Run**
   ```bash
   git clone https://github.com/zpqnzpqn/DashCut.git
   cd DashCut
   open DashCut.xcodeproj
   ```
   Select the `DashCut` scheme (`My Mac`) in Xcode and press **`Cmd + R`** to build and launch.
3. **First-Time Setup (`Cmd + ,`)**
   - Open Settings to verify the **FFmpeg green status check**, pick your **output root directory**, and enter your **reporter profile** (your National ID is encrypted in the local macOS Login Keychain).
   - For the full workflow walkthrough and keyboard shortcuts, see [User Guide (繁體中文)](docs/user-guide.md).

---

### For AI Agents

Copy-pasteable workspace context and verification commands for coding agents:

```markdown
## DashCut Agent Quickstart
- **Repo Layout**:
  - `Packages/DashCutCore/` — Pure Swift 6 SwiftPM core engine (no SwiftUI dependency); unit & integration tests live in `Tests/DashCutCoreTests/`.
  - `App/` — macOS 14.0+ SwiftUI app target (`Sources/` + `Resources/`).
  - `project.yml` — XcodeGen spec generating `DashCut.xcodeproj`.
- **Environment Check**:
  which ffmpeg ffprobe xcodebuild && (which xcodegen || echo "xcodegen optional unless editing project.yml")
- **Run Core Unit Tests**:
  swift test --package-path Packages/DashCutCore
- **Build macOS App**:
  xcodebuild build -project DashCut.xcodeproj -scheme DashCut -destination 'platform=macOS'
- **Architecture & Safety Rules**:
  1. Read `ARCHITECTURE.md` before modifying any core module or service protocol.
  2. Enforce Swift 6 strict concurrency (`Sendable`, `@MainActor`, `actor`, zero concurrency warnings). Never use `@AppStorage` inside `@Observable` or `kSecUseDataProtectionKeychain = true`.
  3. Never edit `DashCut.xcodeproj/project.pbxproj` directly — modify `project.yml` and run `xcodegen generate`.
  4. Never automate, OCR, or bypass CAPTCHAs on any government reporting portal.
```

---

## Documentation

| Document | Description |
| :--- | :--- |
| [docs/user-guide.md](docs/user-guide.md) | Complete user guide & keyboard shortcuts reference (Traditional Chinese) |
| [docs/portals/kaohsiung-kcg.md](docs/portals/kaohsiung-kcg.md) | Kaohsiung Police portal field mapping, ASP.NET UpdatePanel & live-tested specs |
| [docs/dashcam-formats.md](docs/dashcam-formats.md) | Dashcam filename timestamp formats, `.TS` remuxing & zero-interpolation capture |
| [ARCHITECTURE.md](ARCHITECTURE.md) | System architecture, module boundaries & Swift 6 strict concurrency design |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Contributing guide & adding new city/county `ReportPortalAdapter` implementations |

---

## Privacy & Compliance

- **100% Local Data**: Reporter details stay on your Mac and your National ID is stored encrypted in the macOS Login Keychain. DashCut never sends personal data or media to any third-party server.
- **No CAPTCHA Bypass**: Visual CAPTCHAs must always be solved manually by the user. Verify all case details before submitting, and remember to click the confirmation link in your email for Kaohsiung submissions to take effect.
- **License**: Released under the [MIT License](LICENSE).
