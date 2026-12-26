# DashCut

**繁體中文** | [English](README.en.md)

[![macOS 14.0+](https://img.shields.io/badge/macOS-14.0%2B%20Sonoma-007AFF?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI%20Native-0A84FF)](https://developer.apple.com/xcode/swiftui/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**DashCut** 是一款專為台灣用路人打造的 **macOS 原生 SwiftUI 行車記錄器違規檢舉一站式工具**。從多段影片無縫合併裁剪、零補差值逐幀抓圖與車牌放大標註、MapKit 行政區／三民一二分局智慧判斷，到內嵌高雄市警察局檢舉網站半自動填表與免找檔上傳，全程在單一視窗內流暢完成。

---

## 程式功能說明

- **多段影片合併與 60 MB 共享容量控管**
  - 支援拖放匯入 `.MP4` / `.MOV` / `.TS`（`.MTS` / `.M2TS` 自動透過 FFmpeg 無損重封裝為相容 `.mp4`），依檔名時間戳自動排序。
  - 提供雙拉桿區間裁剪（Trim）、預設一鍵靜音，以及 **H.264（預設）／選配 H.265** 編碼切換：有 60 MB 總容量上限時採用 `libx264` / `libx265` 2-Pass 圖片優先精準壓線；不限容量時啟用 `VideoToolbox` 硬體加速。
- **零補差值逐幀抓圖與像素級放大鏡**
  - 直接從原始來源片段以 `AVAssetImageGenerator`（零容差、原生解析度）擷取無損 PNG，不經螢幕縮放重採樣。
  - 支援逐幀步進（`←` / `→`、`⇧←` / `⇧→`）與像素級放大鏡（Loupe），精準確認車牌最清晰影格。
- **非破壞性圖片二次加工**
  - 支援**點選／拖曳建立車牌放大泡泡框（Callout）**，並鎖定來源框與放大框等比同步縮放；同時內建裁切、紅框、箭頭、隱私馬賽克與選配時間戳浮水印。
  - 匯出時自動壓縮為單張 `< 4 MB` JPEG，保留原始無損 PNG 備份。
- **智慧案件表單與台灣 Top 10 違規範本**
  - 內建道交條例第 7-1 條 **7 日法定檢舉期限倒數提醒**。
  - 整合 MapKit 自動解析行政區、離線**三民一／二分局折線分類器**（民族一路 8 節點邊界），以及互動式**地圖放大頭針選點**（自動組裝「○○路○○號前」或一鍵轉為路口格式）。
  - 內建台灣／WoWtchout 常見 **Top 10 可檢舉違規範本**（5 大分類＋釘選常用晶片一鍵套用）。
- **高雄市警察局一站式半自動送件**
  - 內嵌 `WKWebView` 載入 `policemail.kcg.gov.tw`，支援一鍵勾選聲明、自動填入表單與免找檔自動餵檔；**嚴格保留人工輸入驗證碼（CAPTCHA）**並於送出後提醒前往 Email 點擊確認連結。
  - 透過 `ReportPortalAdapter` 協定設計，方便社群擴充其他縣市檢舉網站。
- **macOS 原生體驗與安全防護**
  - 完整跟隨系統淺色／深色模式、防誤觸全套鍵盤快捷鍵、支援 `⌫` / `⌦` 快速刪除標註與範本，身分證字號加密儲存於 macOS Login Keychain。

---

## 安裝與執行說明

### 給人類使用者（For Humans）

1. **前置需求**
   - **macOS 14.0+ (Sonoma)**（支援 Apple Silicon 與 Intel）
   - **Xcode 16+**（內含 Swift 6 工具鏈）
   - **FFmpeg**（含 `ffprobe`）：
     ```bash
     brew install ffmpeg
     ```
2. **下載並啟動應用程式**
   ```bash
   git clone https://github.com/zpqnzpqn/DashCut.git
   cd DashCut
   open DashCut.xcodeproj
   ```
   在 Xcode 中確認上方執行目標為 `DashCut`（My Mac），按下 **`Cmd + R`** 即可建置並執行。
3. **初次設定（`Cmd + ,`）**
   - 開啟偏好設定，確認 **FFmpeg 綠燈檢測**通過、指定案件**輸出根目錄**，並填寫**檢舉人個人資料**（身分證字號將安全寫入本機 Login Keychain）。
   - 完整操作流程與快捷鍵請見 [完整操作指南](docs/user-guide.md)。

---

### 給 AI Agent（For AI Agents）

以下區塊可直接提供給 Coding Agent 作為工作區上下文與驗證指令：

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

## 詳細文件導覽

| 文件 | 說明 |
| :--- | :--- |
| [docs/user-guide.md](docs/user-guide.md) | 完整操作指南與鍵盤快捷鍵總表（初次設定、剪輯、加工、匯出與送件） |
| [docs/portals/kaohsiung-kcg.md](docs/portals/kaohsiung-kcg.md) | 高雄市警察局檢舉網站欄位、ASP.NET UpdatePanel 與實測規格 |
| [docs/dashcam-formats.md](docs/dashcam-formats.md) | 行車記錄器檔名時間格式、`.TS` 無損重封裝與零補差值抓圖原理 |
| [ARCHITECTURE.md](ARCHITECTURE.md) | 系統分層架構、核心模組邊界與 Swift 6 嚴格併發設計 |
| [CONTRIBUTING.md](CONTRIBUTING.md) | 多縣市 `ReportPortalAdapter` 擴充與開發貢獻指南 |

---

## 隱私與合規聲明

- **資料完全留存本機**：檢舉人基本資料僅存於本機，身分證字號以 macOS Login Keychain 加密保管；DashCut 不會將任何影像或個資上傳至第三方伺服器。
- **絕不破解驗證碼**：所有檢舉表單之圖形驗證碼皆須由使用者親自辨識輸入；送出前請確實核對車牌、時間、地點與違規事實，並於送出高雄市案件後至 Email 信箱點擊確認連結方正式成案。
- **授權條款**：本專案採用 [MIT License](LICENSE) 授權。
