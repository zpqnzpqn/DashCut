# DashCut Architecture

本文件說明 **DashCut** 的系統架構、模組邊界與關鍵技術決策，方便開發者快速理解核心管線與擴充方式。

---

## 1. 模組邊界：`Packages/DashCutCore` vs `App`

DashCut 嚴格分離「純領域引擎」與「macOS SwiftUI 介面層」：

```text
┌────────────────────────────────────────────────────────────────────┐
│  App (macOS SwiftUI Target — DashCut.app)                          │
│  • SwiftUI Views、鍵盤快捷鍵、Toolbar、Settings                     │
│  • @Observable @MainActor 畫面狀態管理                              │
│  • AVPlayer 播放預覽與即時標註疊加（共用 AnnotationGeometry）        │
│  • WKWebView 內嵌檢舉平台（callAsyncJavaScript + runOpenPanelWith）  │
└───────────────────────────────┬────────────────────────────────────┘
                                │ imports DashCutCore
┌───────────────────────────────▼────────────────────────────────────┐
│  Packages/DashCutCore (SwiftPM Library, macOS 14.0+, Swift 6)      │
│  • Models/     不可變值型別 (Sendable / Codable) + AppSettings       │
│  • Protocols/  所有核心服務介面 (SecretStoreProtocol, FFmpegRunning, │
│                VideoEngineProtocol, FrameExtracting, ImageRendering,│
│                LocationResolving, ReportPortalAdapter, CaseExporting)│
│  • Media/      FFmpegRunner, VideoEngine, FrameExtractor,           │
│                TimelineMapper, TimestampParser                      │
│  • Imaging/    AnnotationGeometry, ImageRenderer                    │
│  • Location/   LocationResolver, SanminPrecinctClassifier           │
│  • Portals/    KaohsiungPoliceAdapter, KaohsiungCatalog,            │
│                PortalRegistry                                       │
│  • Export/     CaseExporter, CaseNaming                             │
│  • Security/   KeychainService, InMemorySecretStore                 │
└────────────────────────────────────────────────────────────────────┘
```

### 分層原則
1. **`DashCutCore` 不依賴 SwiftUI 或 AppKit 視窗元件**，僅使用 `Foundation`、`AVFoundation`、`CoreGraphics`、`CoreImage`、`CoreText`、`ImageIO`、`CoreLocation`、`MapKit`、`Security` 與 `Observation`。因此所有核心邏輯皆可透過 `swift test --package-path Packages/DashCutCore` 在無頭環境高速執行測試。
2. **依賴反轉（Dependency Inversion）**：核心服務透過 `Protocols/ServiceProtocols.swift` 定義的協定進行注入，測試可直接替換為假實作（例如 `InMemorySecretStore`、注入 `SearchProvider` / `ReverseGeocodeProvider`、或以 `SyntheticVideoFactory` 產生真實測試影片）。

---

## 2. Swift 6 嚴格併發（Strict Concurrency）設計

專案在 `Package.swift`（`swift-tools-version: 6.0`）與 `project.yml`（`SWIFT_VERSION: "6.0"`、`SWIFT_STRICT_CONCURRENCY: complete`）皆啟用完整嚴格併發檢查，零警告為硬性要求：

- **值型別優先**：所有資料模型（`VideoClip`、`CapturedFrame`、`ImageEditState`、`ViolationCase`、`ExportOptions`、`ExportResult`、`ResolvedLocation`）與純函式工具（`AnnotationGeometry`、`TimestampParser`、`SanminPrecinctClassifier`、`CaseNaming`、`KaohsiungCatalog`）皆為 `Sendable` struct / enum。
- **`actor` 封裝可變 GPU 資源**：`ImageRenderer` 實作為 `public actor`，安全持有可重複使用的 `CIContext` 與 sRGB `CGColorSpace`，避免多幀平行算圖競爭。
- **`OSAllocatedUnfairLock` 保護底層 Process 與記憶體快取**：`FFmpegRunner` 在 `Process` 的 `readabilityHandler`、`terminationHandler` 與 `withTaskCancellationHandler` 之間使用 `OSAllocatedUnfairLock` 同步狀態，確保任務取消時能立即 `terminate()` 子行程且不發生雙重 resume continuation。`InMemorySecretStore` 亦採用 `OSAllocatedUnfairLock` 實作執行緒安全。
- **`@Observable` + `@MainActor`**：`AppSettings` 標註 `@Observable @MainActor`，並以 `@ObservationIgnored private let defaults: UserDefaults` 手動同步持久化（不使用 `@AppStorage`，避免與 `@Observable` 巨集衝突）。
- **Login Keychain 權限相容**：`KeychainService` 採標準 macOS Login Keychain（`kSecClassGenericPassword`），刻意**不**設定 `kSecUseDataProtectionKeychain = true`，確保未沙盒化（`com.apple.security.app-sandbox = false`）的本機與 Developer ID 建置不會觸發 `-34018`（`errSecMissingEntitlement`）。

---

## 3. 影音處理策略：`.TS` 轉封裝、VideoToolbox 與 2-Pass 精準控碼

### 3.1 `.TS` / `.MTS` / `.M2TS` 匯入轉封裝
`AVFoundation` 無法直接可靠解碼 MPEG-TS（`.ts` / `.mts` / `.m2ts`）行車記錄器檔案。`VideoEngine.importClip(url:sessionDirectory:)` 偵測到上述副檔名時：
1. 以 `ffprobe` 探測串流資訊與音訊編碼。
2. 執行 FFmpeg 轉封裝為暫存 `.mp4`：
   - `-fflags +genpts`：補齊或重整缺少的 PTS 時間戳。
   - `-map 0:v:0 -map 0:a:0?`：保留主視訊與選配音訊軌。
   - `-c:v copy`：視訊完全不重編，零畫質損失、毫秒級完成。
   - 音訊若為 `aac` 或 `mp3` 則 `-c:a copy`，其餘（如 PCM / ADPCM）轉為 `-c:a aac -b:a 128k`。
   - `-movflags +faststart`：將 `moov` atom 移至檔頭，加速 `AVPlayer` 隨機尋幀。
3. 啟動時透過 `VideoEngine.cleanupStaleTempSessions(olderThanSeconds:)` 清理超過 24 小時的暫存目錄。

### 3.2 多段合併與編碼三路徑決策（`VideoEngine.exportMergedVideo`）

多段影片合併會先檢查所有片段是否具備相同解析度與視訊編碼（`canUseConcatDemuxer`）：
- **同質片段**：產生 `concat_list.txt` 走 `-f concat -safe 0`（高效能、不重縮放）。
- **異質片段**：自動建立 `filter_complex`（`scale` + `pad` + `setsar=1` + `concat`）統一對齊第一段解析度。

接著依匯出條件選擇三條編碼路徑之一：

| 路徑 | 觸發條件 | 編碼策略 |
| :--- | :--- | :--- |
| **1. 無損快速通道（Stream Copy）** | 無容量上限、無裁剪、不靜音、片段同質且與目標編碼一致 | `-c copy -movflags +faststart` |
| **2. 硬體加速重編（VideoToolbox）** | 無容量上限，但有裁剪／靜音／異質合併或轉碼 | `h264_videotoolbox -q:v 65` 或 `hevc_videotoolbox -q:v 65 -tag:v hvc1` |
| **3. 容量上限 2-Pass 精準控碼** | 指定 `videoBudgetBytes`（例如高雄市 60 MB 共享上限） | `libx264` / `libx265`（`-preset fast`）兩階段編碼；目標總位元率取 `budgetBytes * 0.90 * 8 / duration`，音訊最高 96 kbps（或 ≤ 15% 總頻寬）。若產出仍超過預算，自動以 **0.85x 位元率重試一次 2-Pass**。 |

---

## 4. 60 MB 共享容量預算排序（圖片優先 → 影片預算）

高雄市警察局檢舉平台規定**全部附件（影片＋照片）共享 60 MB 總上限**（檔案數不限）。`CaseExporter.exportCase(...)` 嚴格遵守以下匯出順序：

1. **建立案件資料夾**：透過 `CaseNaming` 產生 `YYYYMMDD_HHmm_<PLATE>`（衝突時自動遞增 `_2`、`_3`）。
2. **先匯出所有佐證照片**：逐張呼叫 `ImageRenderer.renderJPEG(...)`（預設品質 `0.92`，單張上限 `maxImageSizeMB`，預設 4 MB），若開啟 `keepOriginals` 則同步備份原始無損 PNG 至 `originals/`（不計入上傳附件總容量）。
3. **精確加總圖片位元組**：累計 `totalImagesBytes`。
4. **計算剩餘影片容量預算**（`CaseExporter.computeVideoBudgetBytes`）：
   ```swift
   effectiveMaxMB = min(optionsMaxTotalSizeMB, portalMaxTotalSizeMB) // 預設 60.0 MB
   safeTotalBytes = Int64(effectiveMaxMB * 1_048_576.0 * 0.96)       // 預留 4% 封裝與邊界安全係數
   videoBudgetBytes = max(512_000, safeTotalBytes - totalImagesBytes)
   ```
5. **匯出合併／裁剪影片**：將 `videoBudgetBytes` 傳入 `VideoEngine.exportMergedVideo(...)` 執行 2-Pass 控碼。
6. **寫入 `info.txt` 並執行平台驗證**：呼叫 `portal.validate(caseData:fileCount:totalBytes:)`，回傳任何超限、缺漏或 7 日期限提醒。

---

## 5. 共用正規化座標空間與 `AnnotationGeometry`

為了讓 SwiftUI 互動預覽與離線 `CoreGraphics` / `CoreImage` 輸出在任何視窗縮放比例與 1x/2x Retina 螢幕下完全像素對齊，所有標註資料模型（`NormalizedPoint`、`NormalizedRect`）皆以**左上角為原點（Top-Left）的 `[0, 1]` 正規化座標**儲存：

- **單一幾何真值來源（`AnnotationGeometry`）**：
  - `pixelPoint(from:imageSize:origin:)` / `pixelRect(from:imageSize:origin:)`：明確區分 `.topLeft`（SwiftUI）與 `.bottomLeft`（CoreGraphics / CoreImage）原點轉換，杜絕 Y 軸翻轉誤差。
  - `integerPixelRect(...)`：將裁切與泡泡框來源區域對齊至 1x 整數像素邊界。
  - `mapThroughCrop` / `mapFromCrop`：全圖座標與裁切後座標的雙向映射。
  - `connectorSegment(from:to:targetShape:)`：以精確射線交點演算法計算來源框邊緣到目標泡泡框（圓形或圓角矩形）邊緣的最短連接線；兩者重疊時回傳 `nil`，避免線段穿入車牌放大區內部。
  - `arrowHeadPoints` / `arrowShaftEnd`：計算箭頭三角形頂點與退縮後的箭身終點，防止粗線條超出箭尖。
- **`ImageRenderer` 離線管線順序**：
  1. 隱私馬賽克（`CIPixellate` 遮罩）
  2. 影像增強（亮度／對比／銳化）
  3. 局部裁切（若設定 `cropRect`）
  4. 繪製至 1x sRGB `CGContext`：依序疊加車牌泡泡框（含邊緣連接線、裁切放大圖、陰影與邊框）、紅框、箭頭與時間戳浮水印
  5. JPEG 編碼與位元組預算自動降階重編（若超出 `maxBytes`）

---

## 6. `SanminPrecinctClassifier` 三民一／二分局民族一路折線判別邏輯

高雄市三民區於警察局檢舉系統中拆分為「三民一分局」與「三民二分局」，兩者以**民族一路**為南北分界：
- 民族一路以西 → `三民一分局`
- 民族一路以東及民族一路本身 → `三民二分局`

`LocationResolver` 取得 MapKit 搜尋或反向地理編碼的座標與行政區後，若行政區為 `三民區`，立即交由純離線演算法 `SanminPrecinctClassifier.classify(coordinate:)` 判定：

1. **8 節點折線模型（`minzuRoadPolyline`）**：由南向北（緯度遞增）定義民族一路從建國二路／民族陸橋（`22.6340, 120.3147`）至大中一路／高鐵（`22.6775, 120.3208`）的 8 個關鍵路口座標。
2. **線性內插分界經度**：依目標緯度在相鄰兩節點間線性內插出該緯度對應的民族一路中心線經度（超出南北端點時夾限於端點經度）。
3. **局部切平面垂直距離**：計算點到折線各線段的最短垂直距離（公尺）。
4. **路中偏移與邊界提醒**：
   - `onRoadToleranceMeters = 15.0`：距離道路中心線 15 公尺內（即使位於路中偏西側車道）仍歸類為 `三民二分局`。
   - `nearBoundaryThresholdMeters = 30.0`：距離分界線 ≤ 30 公尺時標記 `isNearBoundary = true`，於介面顯示轄區確認提示。

---

## 7. `WKWebView` 內嵌填表與免找檔上傳架構

DashCut 透過 `ReportPortalAdapter` 將平台專屬腳本封裝於 `DashCutCore`，並由 `App` 層的 `WKWebView` 容器執行：

### 7.1 `callAsyncJavaScript` 安全參數注入
- `ReportPortalAdapter` 回傳 `PortalScriptPayload(script: String, arguments: [String: String])`。
- `App` 層透過 `WKWebView.callAsyncJavaScript(payload.script, arguments: payload.arguments, in: nil, contentWorld: .page)` 執行腳本。
- **優勢**：
  1. 檢舉人姓名、身分證字號、地址、備註等皆以 structured arguments 傳入，徹底避免字串拼接造成的 JS Injection 或特殊字元跳脫錯誤。
  2. 支援頂層 `await`，可原生等待 ASP.NET `UpdatePanel` 非同步回傳完成（結合 `Sys.WebForms.PageRequestManager.getInstance().add_endRequest` 與 `MutationObserver` 雙重監聽，並附 4 秒逾時保護），再自動選取 `ContentPlaceHolder1_TitleDropDownList` 違規子項目。
  3. 腳本回傳 `{ matchedIDs, missingIDs }` JSON，讓 UI 清楚呈現已填入與缺少的欄位，並在最後呼叫 `scrollIntoView` 捲動至 `ContentPlaceHolder1_txtCode` 驗證碼欄位（**絕不自動填寫或破解驗證碼**）。

### 7.2 `WKUIDelegate` 免找檔上傳（`runOpenPanelWith`）
- 當使用者已匯出案件並於內嵌網頁點擊「選擇檔案」上傳佐證影音時，macOS `WKWebView` 會觸發 `WKUIDelegate.webView(_:runOpenPanelWith:initiatedByFrame:completionHandler:)`。
- 若存在待上傳的案件附件清單（影片＋已加工 JPEG 照片），DashCut 可直接將這些本機檔案 `URL` 傳入 `completionHandler(urls)`（或提供使用者一鍵切換自動帶入／手動開啟 `NSOpenPanel`），省去在 Finder 逐一選檔的繁瑣步驟，並相容高雄市網站的 10 MB 分塊上傳機制。
