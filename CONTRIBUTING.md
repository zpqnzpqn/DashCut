# Contributing to DashCut

感謝您有興趣為 **DashCut** 貢獻程式碼、文件或新縣市／國道交通違規檢舉平台適配器！本指南說明專案開發規範、如何新增一個 `ReportPortalAdapter`，以及送出 PR 前的驗證流程。

---

## 1. 開發環境準備

- **macOS 14.0+ (Sonoma)**
- **Xcode 16+ / 27+**（Swift 6.0）
- **Homebrew FFmpeg**：`brew install ffmpeg`（整合測試會使用本機 `ffmpeg` / `ffprobe`）
- **XcodeGen**（僅修改 `project.yml` 時需要）：`brew install xcodegen`

---

## 2. 如何新增縣市或國道 `ReportPortalAdapter`

DashCut 以 `ReportPortalAdapter` 協定抽象各縣市警察局與國道公路警察局的檢舉網頁規則，讓新平台擴充無須更動核心影音與匯出管線。

### Step 1：實地勘查目標檢舉網站並撰寫技術文件
1. 在 `docs/portals/<portal-id>.md` 新增一份平台規格文件（參考 [docs/portals/kaohsiung-kcg.md](docs/portals/kaohsiung-kcg.md)），記錄：
   - 入口網址（告知事項頁 → 表單頁）
   - 檔案數上限、單檔上限、總容量上限（MB）、支援影片編碼
   - 法定檢舉天數與驗證規則
   - 精確表單 DOM `id` / `name`、下拉選單代碼、ASP.NET / SPA 非同步更新行為、驗證碼欄位與送出後 Email 驗證流程

### Step 2：建立平台常數目錄（Catalog）
在 `Packages/DashCutCore/Sources/DashCutCore/Portals/` 新增 `<Region>Catalog.swift`，提供該平台的：
- 行政區清單（`districts: [String]`）
- 轄區／分局清單（`precinctAreas: [String]`）
- 違規類別清單（`violationCategories: [ViolationCategoryOption]`）

### Step 3：實作 `ReportPortalAdapter`
在 `Packages/DashCutCore/Sources/DashCutCore/Portals/` 新增 `<Region>PoliceAdapter.swift`，遵循 `ReportPortalAdapter`（定義於 `Packages/DashCutCore/Sources/DashCutCore/Protocols/ServiceProtocols.swift`）：

```swift
import Foundation

public struct ExampleCityPoliceAdapter: ReportPortalAdapter, Sendable {
    public let portalID: String = "example-city"
    public let displayName: String = "範例市警察局（交通違規檢舉）"
    public let entryURL: URL = URL(string: "https://example.gov.tw/report")!
    public let maxFileCount: Int? = 5        // nil 代表不限檔案數
    public let maxTotalSizeMB: Double = 50.0 // 共享總容量上限（MB）

    public var districts: [String] { ExampleCatalog.districts }
    public var precinctAreas: [String] { ExampleCatalog.precinctAreas }
    public var violationCategories: [ViolationCategoryOption] { ExampleCatalog.violationCategories }

    public init() {}

    public func validate(
        caseData: ViolationCase,
        fileCount: Int,
        totalBytes: Int64
    ) -> [PortalValidationIssue] {
        // 驗證 7 日法定檢舉期限、附件數量、總大小與必填欄位
    }

    public func autoAcceptStatementScript() -> PortalScriptPayload {
        // 勾選告知事項並回傳 JSON.stringify({ matchedIDs, missingIDs })
    }

    public func autoFillFormScript(
        profile: ReporterProfile,
        idNumber: String?,
        caseData: ViolationCase
    ) -> PortalScriptPayload {
        // 使用 arguments 字典安全傳遞值，透過 callAsyncJavaScript 執行
        // 最後捲動至驗證碼欄位（嚴禁自動破解或填寫 CAPTCHA）
    }
}
```

> **重要合規規則**：
> - 腳本**絕不可**嘗試 OCR、AI 或任何方式破解／繞過 CAPTCHA 驗證碼。
> - 一律透過 `PortalScriptPayload(script:arguments:)` 傳遞使用者資料，避免直接字串插值造成 JS 注入或跳脫錯誤。
> - 腳本請回傳 `JSON.stringify({ matchedIDs, missingIDs })`，方便除錯與 UI 呈現填表結果。

### Step 4：註冊至 `PortalRegistry`
編輯 `Packages/DashCutCore/Sources/DashCutCore/Portals/PortalRegistry.swift`，將新適配器加入預設 `portals` 陣列：

```swift
public init(portals: [any ReportPortalAdapter] = [
    KaohsiungPoliceAdapter(),
    ExampleCityPoliceAdapter()
]) {
    self.allPortals = portals
}
```

### Step 5：補齊單元測試
在 `Packages/DashCutCore/Tests/DashCutCoreTests/Portals/` 新增對應測試檔（參考 `KaohsiungPortalTests.swift`），覆蓋：
- `portalID`、`entryURL`、`maxFileCount`、`maxTotalSizeMB` 與目錄筆數
- `validate(...)` 邊界條件（7 日內／逾期、超量、缺車牌／地址／違規類別）
- `autoAcceptStatementScript()` 與 `autoFillFormScript(...)` 回傳的 DOM ID 與參數映射

---

## 3. 執行測試與建置指令

送出 PR 前，請確認核心套件測試與完整 macOS App 建置皆為 0 錯誤、0 併發警告：

```bash
# 1. 執行 DashCutCore 所有單元與整合測試
swift test --package-path Packages/DashCutCore

# 2. 若修改過 project.yml，重新產生 Xcode 專案檔
xcodegen generate

# 3. 驗證完整 macOS App 建置（Swift 6 Strict Concurrency）
xcodebuild \
  -project DashCut.xcodeproj \
  -scheme DashCut \
  -configuration Debug \
  -destination 'platform=macOS' \
  build
```

---

## 4. Pull Request 驗收標準

送出 PR 前請自我檢查以下項目：

1. **Swift 6 嚴格併發零警告**：所有新增型別皆正確標註 `Sendable`、`@MainActor` 或 `actor`，不可使用不安全的跨執行緒共享可變狀態。
2. **macOS 14.0+ 相容性**：不引入 macOS 15+ 專屬 API（或加上 `#available(macOS 15.0, *)` 保護）；不在 `@Observable` 類別中使用 `@AppStorage`；不在 Keychain 查詢設定 `kSecUseDataProtectionKeychain = true`。
3. **測試覆蓋**：`swift test --package-path Packages/DashCutCore` 100% 通過，且核心新功能皆附帶可重現的單元測試（建議提供可注入 `now: Date` 或假依賴的測試覆載）。
4. **安全與合規**：不記錄或外洩檢舉人身分證字號；絕不包含任何 CAPTCHA 破解或繞過邏輯。
5. **文件同步**：若新增平台、格式或架構異動，同步更新 `README.md`、`ARCHITECTURE.md` 或 `docs/` 下對應文件。
