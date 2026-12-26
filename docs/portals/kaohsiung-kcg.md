# 高雄市警察局交通違規檢舉平台技術規格（`kaohsiung-kcg`）

本文件彙整 DashCut 針對高雄市政府警察局交通違規檢舉系統（`KaohsiungPoliceAdapter`、`KaohsiungCatalog`）實測驗證後的頁面流程、業務規則、表單 DOM ID 與上傳機制。

---

## 1. 平台基本規則與限制

| 項目 | 實測規格 |
| :--- | :--- |
| 適配器 ID | `kaohsiung-kcg`（`KaohsiungPoliceAdapter`） |
| 入口頁面（告知事項） | `https://policemail.kcg.gov.tw/Statement.aspx` |
| 填表頁面 | `https://policemail.kcg.gov.tw/Mail.aspx` |
| 附件檔案數量上限 | **不限檔案數**（`maxFileCount = nil`，但至少須檢附 1 個佐證檔案） |
| 附件總容量上限 | **60 MB**（所有影片與照片合計；`CaseExporter` 預留 0.96 安全係數） |
| 上傳機制 | 前端採用 **10 MB 分塊上傳（Chunked Upload）**，支援多檔一次選取 |
| 影片編碼說明 | 建議使用標準 **H.264（MP4, `yuv420p`, `+faststart`）** 以確保最佳相容性；亦支援 **H.265 / HEVC**（匯出時強制加上 `-tag:v hvc1` 提升相容性） |
| 法定檢舉期限 | 依《道路交通管理處罰條例》第 7-1 條，須於違規日起 **7 日內** 提出檢舉（違規當日為第 1 日，逾期為阻塞錯誤） |
| 驗證碼 | **4 碼圖形驗證碼**（`ContentPlaceHolder1_txtCode`），**必須由使用者手動輸入** |
| 送出後必要程序 | 送出表單後系統會寄發確認信至檢舉人信箱，**必須點擊 Email 內之驗證連結**案件才會正式成立 |

---

## 2. 第一頁：告知事項同意頁（`Statement.aspx`）

進入 `Statement.aspx` 後，頁面包含 **4 個必選同意勾選框**（`input[type="checkbox"]`）與進入填表頁按鈕。

`KaohsiungPoliceAdapter.autoAcceptStatementScript()` 執行流程：
1. 依序勾選前 4 個 `input[type="checkbox"]` 並派發 `change` 事件。
2. 觸發 `window.__doPostBack('ctl00$ContentPlaceHolder1$IWantToReport', '')`（若無 `__doPostBack` 則回退點擊 `#ContentPlaceHolder1_IWantToReport` / `[name="ctl00$ContentPlaceHolder1$IWantToReport"]`）導向 `Mail.aspx`。
3. 回傳 `{ matchedIDs, missingIDs }` 供 App 驗證 DOM 結構是否異動。

---

## 3. 第二頁：檢舉表單 DOM ID 對照（`Mail.aspx`）

### 3.1 檢舉人基本資料

| 欄位 | DOM ID / 定位方式 | 說明 |
| :--- | :--- | :--- |
| 姓名 | `ContentPlaceHolder1_Name` | 文字輸入框 |
| 身分證字號 | `ContentPlaceHolder1_txtCardID` | 文字輸入框（來源為 macOS Login Keychain） |
| 聯絡地址 | `ContentPlaceHolder1_ucsAddress_txtAddress` | 文字輸入框 |
| 電子郵件 | `ContentPlaceHolder1_EMail` | 文字輸入框（用於接收確認信） |
| 聯絡電話 | `ContentPlaceHolder1_Phone` | 文字輸入框 |
| 國籍 | 依 `<label>` 文字或 radio `value` 比對 | 對應 `ReporterProfile.nationality` |
| 性別 | 依 `<label>` 文字或 radio `value` 比對 | 對應 `ReporterProfile.gender` |

### 3.2 違規事實與地點

| 欄位 | DOM ID / 定位方式 | 說明 |
| :--- | :--- | :--- |
| 違規事件類別 | `ContentPlaceHolder1_ddlViolationEventCategory` | `<select>`，共 18 項（代碼 `147`–`165`，不含 `160`）；變更時觸發 ASP.NET `UpdatePanel` AutoPostBack |
| 違規項目子選單 | `ContentPlaceHolder1_TitleDropDownList` | `<select>`，由上一欄 AutoPostBack 動態載入選項 |
| 違規內容說明／備註 | `ContentPlaceHolder1_Content` | `<textarea>` |
| 違規行政區（地點） | `ContentPlaceHolder1_uscPlace_ddlArea`（回退 `select[id*="uscPlace"]`） | 第一組行政區 `<select>`（38 個高雄市行政區） |
| 違規詳細地址 | `ContentPlaceHolder1_uscPlace_txtAddress` | 文字輸入框 |
| 違規車牌（前半段） | `ContentPlaceHolder1_LicenseNo` | 依 `-` 拆分並大寫去空白後的前半段（若無 `-` 則全數填入此欄） |
| 違規車牌（後半段） | `ContentPlaceHolder1_LicenseNo2` | 依 `-` 拆分後的後半段 |
| 違規時間 | `ContentPlaceHolder1_ViolationDate` | 格式 `yyyy-MM-dd HH:mm`（固定以 `Asia/Taipei` 時區格式化） |
| 違規轄區／分局 | `ContentPlaceHolder1_ViolationArea` | 第二組區域 `<select>`（共 40 項：`三民一分局`、`三民二分局` + 38 個行政區） |
| 違規車種 | `ContentPlaceHolder1_rblCarType_0` … `ContentPlaceHolder1_rblCarType_5` | 6 個單選按鈕（見第 4 節） |
| 圖形驗證碼 | `ContentPlaceHolder1_txtCode` | 腳本僅呼叫 `scrollIntoView` 捲動至此，**絕不自動填入** |

> **雙行政區／轄區選單設計**：高雄市表單同時具有「違規地點行政區（`uscPlace_ddlArea`）」與「管轄分局／區域（`ViolationArea`）」兩個下拉選單。當案件位於三民區時，前者填 `三民區`，後者須依民族一路分界填入 `三民一分局` 或 `三民二分局`；其他 37 個行政區則兩者填入相同區名。

---

## 4. 6 種違規車種對照（`VehicleType`）

| `radioIndex` | DOM ID | 顯示名稱 | `VehicleType` Case |
| :---: | :--- | :--- | :--- |
| `0` | `ContentPlaceHolder1_rblCarType_0` | 汽車 | `.car` |
| `1` | `ContentPlaceHolder1_rblCarType_1` | 拖車 | `.trailer` |
| `2` | `ContentPlaceHolder1_rblCarType_2` | 重機 | `.heavyMotorcycle` |
| `3` | `ContentPlaceHolder1_rblCarType_3` | 輕機 | `.lightMotorcycle` |
| `4` | `ContentPlaceHolder1_rblCarType_4` | 動力機械 | `.powerMachinery` |
| `5` | `ContentPlaceHolder1_rblCarType_5` | 臨時車牌 | `.tempPlate` |

---

## 5. 18 項違規事件類別（`ContentPlaceHolder1_ddlViolationEventCategory`）

以下代碼與標題定義於 `KaohsiungCatalog.violationCategories`（注意官方代碼跳過 `160`）：

| 代碼 (`value`) | 違規事件類別名稱 |
| :---: | :--- |
| `147` | 駕駛人違規裝載(第30條) |
| `148` | 車輛物件不穩妥或脫落(第30條之1) |
| `149` | 駕駛人不當行為(第31條、第31條之1) |
| `150` | 高、快速公路不當駕駛及裝載(第33條) |
| `151` | 高、快速公路人員及車輛管制(第33條) |
| `152` | 高、快速公路人員及車輛管制(第92條) |
| `153` | 不當駕駛行為(燈光)(第42條) |
| `154` | 不當駕駛行為(危險駕車)(第43條) |
| `155` | 不當駕駛行為(停讓行人)(第44條) |
| `156` | 不當駕駛行為(車道 、避讓)(第45條) |
| `157` | 不當駕駛行為(超車)(第47條) |
| `158` | 不當駕駛行為(轉彎、變換車道)(第48條) |
| `159` | 不當駕駛行為(迴車)(第49條) |
| `161` | 不當駕駛行為(闖紅燈)(第53條、第53條之1) |
| `162` | 不當駕駛行為(闖平交道)(第54條) |
| `163` | 不當駕駛行為(第60條) |
| `164` | 違規臨時停車(第55條) |
| `165` | 違規停車(特定地點)(第56條) |

### ASP.NET `UpdatePanel` AutoPostBack 同步策略
當 `ContentPlaceHolder1_ddlViolationEventCategory` 值改變時，網頁會觸發 ASP.NET WebForms `UpdatePanel` 非同步局部重繪 `ContentPlaceHolder1_TitleDropDownList`。`KaohsiungPoliceAdapter.autoFillFormScript(...)` 在執行 `callAsyncJavaScript` 時採用雙重監聽機制等待重繪完成：
1. 若存在 `Sys.WebForms.PageRequestManager.getInstance()`，註冊一次性 `add_endRequest` 監聽器。
2. 同步於 `TitleDropDownList` 父節點掛載 `MutationObserver` 偵測子選項更新。
3. 設 4 秒安全逾時（`setTimeout(..., 4000)`），避免網路異常時腳本永遠掛起。
4. 等待結束後再以精確比對或子字串比對選取 `violationSubItem`。

---

## 6. 38 個行政區與 40 個轄區選項

- **`KaohsiungCatalog.districts`（38 區）**：三民區、左營區、新興區、前金區、苓雅區、鼓山區、鳳山區、前鎮區、小港區、楠梓區、鹽埕區、仁武區、大社區、鳥松區、大樹區、大寮區、林園區、岡山區、橋頭區、梓官區、燕巢區、彌陀區、永安區、路竹區、湖內區、茄萣區、阿蓮區、田寮區、旗山區、美濃區、內門區、杉林區、甲仙區、六龜區、茂林區、桃源區、那瑪夏區、旗津區。
- **`KaohsiungCatalog.precinctAreas`（40 項）**：`三民一分局`、`三民二分局` 加上上述 38 區。

---

## 7. 送件提醒事項

1. 所有欄位填畢並透過 10 MB 分塊上傳完成後，請檢視頁面上的檔案清單與預覽。
2. 手動辨識並輸入 4 碼圖形驗證碼（`ContentPlaceHolder1_txtCode`），確認無誤後點擊送出。
3. **務必開啟電子郵件信箱點擊確認驗證連結**，未完成信箱驗證的檢舉案件不會進入受理程序。
