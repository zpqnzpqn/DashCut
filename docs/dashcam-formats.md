# 行車記錄器格式、時間戳記解析與零補差值抓圖規格

本文件說明 DashCut 支援的行車記錄器檔名時間戳記格式、`.TS` / `.MTS` / `.M2TS` 無損轉封裝行為，以及原生解析度逐幀抓圖機制。

---

## 1. 支援的行車記錄器檔名時間戳記格式

`TimestampParser.parseFromFilename(_:timeZone:)` 會去除副檔名後，依**由最具體（4 位數西元年）到 2 位數年份**的順序套用 6 組正規表達式規則，完整涵蓋以下 7 種常見台灣市售行車記錄器檔名格式（涵蓋 Mio、Viofo、Garmin、DOD、響尾蛇、Polaroid、HP、快譯通等品牌）：

| # | 常見檔名格式 | 範例檔名 | 對應規則 |
| :-: | :--- | :--- | :--- |
| 1 | `YYYY-MM-DD_HH-MM-SS`（支援 `-`、`_`、`.`、空白分隔） | `2026-12-26_14-30-00.mov` | Rule 1（4 位數年，完整分隔符） |
| 2 | `YYYY-MM-DDTHH-MM-SS`（ISO-8601 風格 `T` 分隔） | `2026-12-26T14-30-00.mp4` | Rule 1（4 位數年，完整分隔符） |
| 3 | `YYYY_MMDD_HHMMSS`（Viofo 等常見格式，含鏡頭後綴） | `2026_1226_143000_001.MP4` | Rule 2（4 位數年，`YYYY_MMDD_HHMMSS`） |
| 4 | `YYYYMMDD_HHMMSS` / `YYYYMMDD-HHMMSS`（含前綴如 `NO`、`REC_` 與前後鏡後綴 `_F`/`_R`） | `20261226_143000.mp4`、`NO20261226-143000-000123.MP4`、`REC_20261226_143000_F.mp4` | Rule 3（4 位數年，`YYYYMMDD[-_]HHMMSS`） |
| 5 | 緊湊 14 碼 `YYYYMMDDHHMMSS`（可含序號後綴） | `20261226143000_0001.mp4`、`20261226143000.mp4` | Rule 4（4 位數年，14 碼連續數字） |
| 6 | 2 位數年 `YYMMDD-HHMMSS` / `YYMMDD_HHMMSS`（常見於 `.TS` 記錄器前綴 `FILE`/`MOVI` 與 `F`/`R` 後綴） | `FILE261226-143012F.TS`、`MOVI261226_143012R.MP4` | Rule 5（2 位數年自動加 2000） |
| 7 | 緊湊 12 碼 `YYMMDDHHMMSS`（可含前綴與鏡頭後綴） | `REC261226143012F.mp4` | Rule 6（2 位數年自動加 2000） |

### 日期合法性驗證與回退鏈（`TimestampParser.detectStartDate`）
- **嚴格日期驗證**：拒絕非法或自動進位日期（例如 `2 月 30 日` 不會被靜默轉為 `3 月 2 日`），年份範圍限制於 `2000...2099`。
- **三層回退偵測**：
  1. 優先解析檔名時間戳記（`parseFromFilename`）。
  2. 若檔名無時間資訊，讀取 `AVURLAsset` 的 `.creationDate` 中繼資料（支援 `Date` 與 ISO-8601 字串）。
  3. 最後回退至檔案系統的 `contentModificationDate` 或 `creationDate`。
- **裁剪偏移調整**：透過 `TimestampParser.adjustedDate(baseDate:trimStartSeconds:)` 依裁剪起點或抓圖所在片段本地時間自動推算精確違規時間。

---

## 2. `.TS` / `.MTS` / `.M2TS` 無損轉封裝行為

許多行車記錄器為避免斷電毀損整段錄影，會採用 MPEG-TS（`.ts`、`.mts`、`.m2ts`）容器錄製。由於 macOS `AVFoundation`／`AVPlayer` 無法直接穩定播放與精準逐幀尋址 MPEG-TS 檔案，`VideoEngine.importClip(url:sessionDirectory:)` 會在匯入時自動執行快速轉封裝：

```bash
ffmpeg -y -fflags +genpts \
  -i <input.ts> \
  -map 0:v:0 -map 0:a:0? \
  -c:v copy \
  -c:a copy \                 # 若音訊非 aac/mp3，改為 -c:a aac -b:a 128k
  -movflags +faststart \
  <sessionDir>/<uuid>_<stem>.mp4
```

### 關鍵行為說明
1. **視訊無損直拷（`-c:v copy`）**：不重新編碼視訊幀，保留行車記錄器原始畫質與原生解析度，轉封裝耗時通常僅數十至數百毫秒。
2. **智慧音訊處理**：先以 `ffprobe` 檢測音訊編碼；若為 `aac` 或 `mp3` 直接 `-c:a copy`，其餘 MP4 不相容格式（如 PCM / ADPCM）則僅轉碼音訊為 `aac 128k`。若影片無音軌則透過 `-map 0:a:0?` 安全略過。
3. **時間戳修復與快速尋幀**：`-fflags +genpts` 修正 MPEG-TS 常見的 PTS 缺漏或不連續問題；`-movflags +faststart` 將索引表置於檔頭，確保 `AVPlayer` 與 `AVAssetImageGenerator` 可即時隨機跳轉。
4. **原始檔案不異動**：轉封裝結果僅存放於暫存 session 目錄（`VideoClip.playbackURL`），不修改使用者的原始行車記錄器檔案（`VideoClip.originalURL`）；超過 24 小時的舊暫存目錄會由 `VideoEngine.cleanupStaleTempSessions` 自動清理。

---

## 3. 零補差值逐幀抓圖（Zero-Interpolation Frame Capture）

檢舉車牌最怕經過預覽視窗縮放、螢幕截圖或非精準尋幀導致車牌模糊。`FrameExtractor` 採用**原生來源片段直抽**策略，完全避免補差值縮放：

1. **多段時間軸精確反查**：透過 `TimelineMapper` 將合併時間軸秒數映射回對應的單一原始 `VideoClip` 與該片段內的本地時間 `localTimeSeconds`（並避開片尾最後 1–2ms 的 EOF 邊界）。
2. **零容忍度與零縮放設定**：
   ```swift
   let generator = AVAssetImageGenerator(asset: AVURLAsset(url: clip.playbackURL))
   generator.requestedTimeToleranceBefore = .zero
   generator.requestedTimeToleranceAfter = .zero
   generator.appliesPreferredTrackTransform = true
   generator.maximumSize = .zero // 不縮放，輸出 100% 原始像素尺寸
   ```
   - `requestedTimeToleranceBefore/After = .zero` 強制解碼精確指定時間點的畫格（不跳回最近的 keyframe）。
   - `maximumSize = .zero` 確保 1080p / 2K / 4K 影片皆以 **1x 原生像素尺寸** 輸出，完全不經過視窗 UI 或 Retina 縮放補差值。
3. **無損 PNG 中繼儲存**：擷取到的 `CGImage` 直接透過 `ImageIO` 寫入無損 PNG，供後續非破壞性加工（裁切、車牌泡泡框放大、銳化）讀取，避免多次 JPEG 壓縮劣化。
4. **有理數逐幀步進（`FrameExtractor.stepTime`）**：對常見 NTSC 與整數幀率使用精確有理數幀長（`23.976` → `1001/24000`、`29.97` → `1001/30000`、`59.94` → `1001/60000`、`119.88` → `1001/120000`），避免長時間按 `←` / `→` 逐幀微調時累積浮點誤差。
