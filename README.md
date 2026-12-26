# DashCut

[![macOS 14.0+](https://img.shields.io/badge/macOS-14.0%2B%20Sonoma-007AFF?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI%20Native-0A84FF)](https://developer.apple.com/xcode/swiftui/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**DashCut** 是一款專為台灣用路人設計的 **macOS 原生 SwiftUI 行車記錄器違規檢舉一站式工具**。從多段行車記錄器影片匯入、合併裁剪、零補差值逐幀抓圖、車牌泡泡框放大與加工、MapKit 行政區／三民一二分局智慧判斷，到內嵌高雄市警察局檢舉網頁半自動填表與免找檔一鍵上傳，全程在單一原生視窗內完成。

---

## 核心功能（Phase 1）

- **多段影片匯入與無縫時間軸**
  - 支援拖放匯入多段 `.mp4` / `.mov` / `.ts` / `.mts` / `.m2ts` 行車記錄器影片，自動依檔名時間戳記（支援 7 種常見行車記錄器格式，並回退至 `AVAsset` 中繼資料與檔案時間）排序。
  - `.TS` / `.MTS` / `.M2TS` 影片匯入時自動透過 FFmpeg 無損轉封裝為相容 `AVFoundation` 的 `.mp4`（視訊 stream copy，非 AAC/MP3 音訊轉為 AAC 128k），並搭配 `+genpts` 修正時間戳。
- **精準裁剪與 60 MB 共享容量預算**
  - 支援時間軸設定起訖點（In/Out）、預設靜音（移除車內對話）、H.264 / H.265 編碼切換。
  - **圖片優先預算演算法**：先匯出所有加工後 JPEG 佐證照片並精確計量位元組數，再計算剩餘影片容量上限（保留安全係數 `0.96`），透過 FFmpeg 2-Pass 精準控碼（必要時自動以 0.85x 位元率重試一次），確保整案影片＋照片總大小符合高雄市警察局 60 MB 限制。
- **零補差值逐幀抓圖與原生畫質加工**
  - 直接從原始來源片段以 `AVAssetImageGenerator`（`requestedTimeToleranceBefore/After = .zero`、`maximumSize = .zero`）擷取 1x 原生解析度無損 PNG，不經螢幕縮放重採樣。
  - 非破壞性圖片加工：局部裁切、**車牌泡泡框放大（Callout，支援圓形／圓角矩形與自動邊緣連接線）**、紅框、箭頭、隱私馬賽克（`CIPixellate`）、選配時間戳浮水印、自動亮度與對比／銳化微調。
- **MapKit 行政區查詢與三民一／二分局自動判別**
  - 內建高雄市 38 個行政區與 40 個轄區選項，支援中文／英文地名解析與地圖插針反向地理編碼（自動組裝「路名＋門牌號前」或一鍵切換「與 路口」草稿）。
  - 針對三民區內建離線 `SanminPrecinctClassifier`，以**民族一路 8 節點折線**自動判別西側為「三民一分局」、東側與民族一路線上為「三民二分局」，距離邊界 ≤ 30 公尺時主動提示使用者再次確認。
  - 內建法定 **7 日檢舉期限**（道交條例第 7-1 條）即時狀態提醒，以及常用地點／常見違規項目預設範本。
- **高雄市警察局內嵌網頁半自動填表與免找檔上傳**
  - 內嵌 `WKWebView` 直接開啟 `https://policemail.kcg.gov.tw/Statement.aspx` → `Mail.aspx`。
  - 一鍵勾選 4 個告知事項同意框並進入填表頁；自動填入檢舉人資料（身分證字號安全儲存於 macOS Login Keychain）、兩段式車牌、車種、違規時間、行政區與轄區分局，並自動等待 ASP.NET `UpdatePanel` 非同步回傳後選取違規子項目，最後捲動至驗證碼欄位交由使用者手動輸入。
  - 透過 `WKUIDelegate` 攔截檔案選擇對話框（`runOpenPanelWith`），自動遞交剛匯出的佐證影片與照片清單，免去在 Finder 手動翻找檔案。

---

## 系統需求

| 項目 | 需求 |
| :--- | :--- |
| 作業系統 | **macOS 14.0+ (Sonoma)**（Apple Silicon 與 Intel 皆支援） |
| FFmpeg | 須安裝 Homebrew `ffmpeg`（內含 `ffprobe`）：`brew install ffmpeg` |
| 開發工具 | Xcode 16+ / 27+（Swift 6.0） |
| XcodeGen | 選配（專案已附帶 `DashCut.xcodeproj`，僅修改 `project.yml` 時需使用 `xcodegen generate`） |

---

## 快速開始與建置指令

### 1. 安裝 FFmpeg

```bash
brew install ffmpeg
```

DashCut 預設依序搜尋 `/opt/homebrew/bin/ffmpeg`、`/usr/local/bin/ffmpeg`、`/usr/bin/ffmpeg`，也可於應用程式設定（`Cmd + ,`）中自訂路徑。

### 2. 開啟專案或從命令列執行測試

```bash
# 以 Xcode 開啟專案並建置執行
open DashCut.xcodeproj

# 執行核心套件 DashCutCore 單元測試
swift test --package-path Packages/DashCutCore

# 若有修改 project.yml，重新產生 Xcode 專案檔
xcodegen generate
```

---

## 專案結構與模組分類

```text
DashCut/
├── project.yml                         # XcodeGen 專案設定（Swift 6 / macOS 14.0+）
├── DashCut.xcodeproj/                  # 預先產生的 Xcode 專案檔
├── App/                                # macOS SwiftUI 應用程式層（UI、狀態、WKWebView 整合）
│   ├── Sources/                        # SwiftUI 視圖、ViewModel、WebView 橋接
│   └── Resources/
│       ├── Assets.xcassets/            # AppIcon 與靜態資源
│       ├── DashCut.entitlements        # Unsandboxed + Hardened Runtime 權限設定
│       └── Info.plist
├── Packages/
│   └── DashCutCore/                    # 純 Swift 6 獨立核心引擎套件（無 SwiftUI 依賴）
│       ├── Package.swift
│       ├── Sources/DashCutCore/
│       │   ├── Models/                 # AppSettings, VideoClip, CapturedFrame, ImageAnnotation,
│       │   │                           # ViolationCase, ExportOptions, ReporterProfile, Presets
│       │   ├── Protocols/              # ServiceProtocols（所有核心服務抽象介面）
│       │   ├── Media/                  # FFmpegRunner, VideoEngine, FrameExtractor,
│       │   │                           # TimelineMapper, TimestampParser
│       │   ├── Imaging/                # AnnotationGeometry, ImageRenderer（CoreImage/CoreGraphics）
│       │   ├── Location/               # LocationResolver, SanminPrecinctClassifier
│       │   ├── Portals/                # ReportPortalAdapter, KaohsiungPoliceAdapter,
│       │   │                           # KaohsiungCatalog, PortalRegistry
│       │   ├── Export/                 # CaseExporter, CaseNaming
│       │   └── Security/               # KeychainService, InMemorySecretStore
│       └── Tests/DashCutCoreTests/     # 完整單元與整合測試（含 SyntheticVideoFactory）
└── docs/
    ├── dashcam-formats.md              # 行車記錄器檔名時間格式、.TS 轉封裝與零補差值抓圖規格
    └── portals/
        └── kaohsiung-kcg.md            # 高雄市警察局檢舉系統實測 DOM 與業務規則參考
```

---

## 快捷鍵一覽

| 快捷鍵 | 功能 |
| :--- | :--- |
| `Space` | 播放／暫停影片 |
| `←` / `→` | 逐幀退後／前進（依據影片精確有理數 FPS） |
| `Shift + ←` / `Shift + →` | 快速跳轉（±10 幀或 ±1 秒） |
| `I` / `O` | 設定裁剪起點（In）／裁剪終點（Out） |
| `C` | 擷取目前畫面為原生解析度靜態佐證圖 |
| `Cmd + Z` | 復原上一步標註編輯 |
| `Cmd + N` | 建立新案件（清空目前工作區） |
| `Cmd + ,` | 開啟偏好設定（檢舉人資料、FFmpeg 路徑、匯出預設） |

---

## 隱私與合規聲明

1. **個資僅存於本機**：檢舉人基本資料僅存放於本機 `UserDefaults`，**身分證字號則加密儲存於 macOS Login Keychain**（Service: `com.zpqnzpqn.DashCut`），DashCut 不會將任何個人資料、影片或照片傳送至第三方伺服器。
2. **絕不繞過驗證碼（CAPTCHA）**：DashCut 僅輔助填入表單欄位與捲動畫面，**絕不**使用 OCR、AI 或任何自動化手段破解或繞過檢舉網站的圖形驗證碼；驗證碼必須由使用者親自辨識並輸入。
3. **使用者最終確認義務**：所有違規事實、車牌號碼、違規時間、行政區／分局轄區與佐證影音內容，皆須由使用者於送出前逐一核對確認。送出高雄市警察局檢舉表單後，**務必前往電子郵件信箱點擊驗證連結**，案件才會正式成立受理。
4. **法規遵循**：請確實遵守《道路交通管理處罰條例》第 7-1 條等相關規定，於違規日起 7 日內檢具清晰客觀之科學儀器取得之證據資料提出檢舉。

---

## 授權條款

本專案採用 [MIT License](LICENSE) 授權。詳見 `LICENSE` 檔案。
