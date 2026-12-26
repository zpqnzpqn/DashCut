import Foundation

/// Portal adapter for the Kaohsiung City Police Department traffic violation reporting system
/// (`https://policemail.kcg.gov.tw/Statement.aspx` -> `Mail.aspx`).
public struct KaohsiungPoliceAdapter: ReportPortalAdapter, Sendable {

    public let portalID: String = "kaohsiung-kcg"
    public let displayName: String = "高雄市警察局（交通違規檢舉）"
    public let entryURL: URL = URL(string: "https://policemail.kcg.gov.tw/Statement.aspx")!
    public let maxFileCount: Int? = nil
    public let maxTotalSizeMB: Double = 60.0

    public var districts: [String] { KaohsiungCatalog.districts }
    public var precinctAreas: [String] { KaohsiungCatalog.precinctAreas }
    public var violationCategories: [ViolationCategoryOption] { KaohsiungCatalog.violationCategories }

    public init() {}

    /// Splits a license plate string on `-`, trimming whitespace and uppercasing.
    /// If no `-` is present, the entire normalized string is returned as `prefix` with an empty `suffix`.
    public static func splitLicensePlate(_ plate: String) -> (prefix: String, suffix: String) {
        let normalized = plate
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard let hyphenIndex = normalized.firstIndex(of: "-") else {
            return (prefix: normalized, suffix: "")
        }
        let prefix = normalized[..<hyphenIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        let suffixStart = normalized.index(after: hyphenIndex)
        let suffix = normalized[suffixStart...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (prefix: prefix, suffix: suffix)
    }

    public func validate(
        caseData: ViolationCase,
        fileCount: Int,
        totalBytes: Int64
    ) -> [PortalValidationIssue] {
        validate(caseData: caseData, fileCount: fileCount, totalBytes: totalBytes, now: Date())
    }

    /// Deterministic validation overload allowing tests to inject `now`.
    public func validate(
        caseData: ViolationCase,
        fileCount: Int,
        totalBytes: Int64,
        now: Date
    ) -> [PortalValidationIssue] {
        var issues: [PortalValidationIssue] = []

        // 1. Statutory 7-day deadline
        let deadlineStatus = DeadlineStatus.evaluate(
            violationDate: caseData.violationDate,
            now: now,
            maxDays: 7
        )
        switch deadlineStatus {
        case .expired(let daysOver):
            issues.append(
                PortalValidationIssue(
                    message: "違規日期已超過法定 7 日檢舉期限（逾期 \(daysOver) 天）。",
                    isBlocking: true
                )
            )
        case .urgent(let daysLeft):
            issues.append(
                PortalValidationIssue(
                    message: "違規日期接近 7 日檢舉期限（剩餘 \(daysLeft) 天），請盡速送件。",
                    isBlocking: false
                )
            )
        case .safe:
            break
        }

        // 2. Total attachment size (60 MB)
        let maxBytes = Int64(maxTotalSizeMB * 1024.0 * 1024.0)
        if totalBytes > maxBytes {
            issues.append(
                PortalValidationIssue(
                    message: "附件總大小超過高雄市警察局 \(Int(maxTotalSizeMB)) MB 上限。",
                    isBlocking: true
                )
            )
        }

        // 3. File count (>= 1)
        if fileCount < 1 {
            issues.append(
                PortalValidationIssue(
                    message: "至少須檢附 1 個佐證檔案（影片或照片）。",
                    isBlocking: true
                )
            )
        }

        // 4. Required case metadata fields
        if caseData.licensePlate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(
                PortalValidationIssue(
                    message: "請填寫違規車牌號碼。",
                    isBlocking: true
                )
            )
        }

        if caseData.district.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(
                PortalValidationIssue(
                    message: "請選擇違規行政區。",
                    isBlocking: true
                )
            )
        }

        if caseData.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(
                PortalValidationIssue(
                    message: "請填寫違規地點詳細地址。",
                    isBlocking: true
                )
            )
        }

        if caseData.violationCategoryCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(
                PortalValidationIssue(
                    message: "請選擇違規項目類別。",
                    isBlocking: true
                )
            )
        }

        return issues
    }

    public func autoAcceptStatementScript() -> PortalScriptPayload {
        let script = """
        const matchedIDs = [];
        const missingIDs = [];

        const checkboxes = Array.from(document.querySelectorAll('input[type="checkbox"]'));
        const expectedCount = 4;
        for (let i = 0; i < Math.min(checkboxes.length, expectedCount); i++) {
            const cb = checkboxes[i];
            cb.checked = true;
            cb.dispatchEvent(new Event('change', { bubbles: true }));
            matchedIDs.push(cb.id || cb.name || ('checkbox_' + i));
        }
        for (let i = checkboxes.length; i < expectedCount; i++) {
            missingIDs.push('agreement_checkbox_' + i);
        }

        const reportBtn =
            document.getElementById('ContentPlaceHolder1_IWantToReport') ||
            document.querySelector('[name="ctl00$ContentPlaceHolder1$IWantToReport"]');

        if (typeof window.__doPostBack === 'function') {
            matchedIDs.push('ContentPlaceHolder1_IWantToReport');
            window.__doPostBack('ctl00$ContentPlaceHolder1$IWantToReport', '');
        } else if (reportBtn) {
            matchedIDs.push(reportBtn.id || 'ContentPlaceHolder1_IWantToReport');
            reportBtn.click();
        } else {
            missingIDs.push('ContentPlaceHolder1_IWantToReport');
        }

        return JSON.stringify({ matchedIDs, missingIDs });
        """
        return PortalScriptPayload(script: script, arguments: [:])
    }

    public func autoFillFormScript(
        profile: ReporterProfile,
        idNumber: String?,
        caseData: ViolationCase
    ) -> PortalScriptPayload {
        let plateParts = Self.splitLicensePlate(caseData.licensePlate)
        let formattedDate = Self.formatViolationDate(caseData.violationDate)
        let precinctArea = caseData.precinctArea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? caseData.district
            : caseData.precinctArea

        let arguments: [String: String] = [
            "name": profile.name,
            "idNumber": idNumber ?? "",
            "reporterAddress": profile.address,
            "email": profile.email,
            "phone": profile.phone,
            "nationality": profile.nationality.rawValue,
            "gender": profile.gender.rawValue,
            "violationCategoryCode": caseData.violationCategoryCode,
            "violationSubItem": caseData.violationSubItem,
            "notes": caseData.notes,
            "district": caseData.district,
            "address": caseData.address,
            "platePrefix": plateParts.prefix,
            "plateSuffix": plateParts.suffix,
            "violationDate": formattedDate,
            "precinctArea": precinctArea,
            "carTypeIndex": String(caseData.vehicleType.radioIndex)
        ]

        let script = """
        const matchedIDs = [];
        const missingIDs = [];

        const markMatched = (id) => {
            if (id && !matchedIDs.includes(id)) {
                matchedIDs.push(id);
            }
        };

        const markMissing = (id) => {
            if (id && !missingIDs.includes(id)) {
                missingIDs.push(id);
            }
        };

        const triggerEvents = (el) => {
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
            el.dispatchEvent(new Event('blur', { bubbles: true }));
        };

        const setTextValue = (id, value) => {
            const el = document.getElementById(id);
            if (!el) {
                markMissing(id);
                return false;
            }
            if (value !== undefined && value !== null && value !== '') {
                el.value = value;
                triggerEvents(el);
            }
            markMatched(id);
            return true;
        };

        const selectRadioByLabel = (labelText, fallbackKey) => {
            if (!labelText) {
                return false;
            }
            const labels = Array.from(document.querySelectorAll('label'));
            for (const label of labels) {
                const text = (label.textContent || '').trim();
                if (text === labelText) {
                    const forId = label.getAttribute('for');
                    const input = forId
                        ? document.getElementById(forId)
                        : label.querySelector('input[type="radio"]');
                    if (input && input.type === 'radio') {
                        input.checked = true;
                        triggerEvents(input);
                        markMatched(input.id || fallbackKey);
                        return true;
                    }
                }
            }
            const radios = Array.from(document.querySelectorAll('input[type="radio"]'));
            for (const radio of radios) {
                if ((radio.value || '').trim() === labelText) {
                    radio.checked = true;
                    triggerEvents(radio);
                    markMatched(radio.id || fallbackKey);
                    return true;
                }
            }
            markMissing(fallbackKey);
            return false;
        };

        const selectOption = (el, target, allowSubstring, fallbackId) => {
            const recordId = (el && el.id) ? el.id : fallbackId;
            if (!el) {
                markMissing(recordId);
                return false;
            }
            if (!target) {
                markMatched(recordId);
                return true;
            }
            const normalized = target.trim();
            const options = Array.from(el.options || []);
            let matchedOption = options.find(
                (opt) => opt.value === normalized || (opt.text || '').trim() === normalized
            );
            if (!matchedOption && allowSubstring) {
                matchedOption = options.find((opt) => (opt.text || '').includes(normalized));
            }
            if (matchedOption) {
                el.value = matchedOption.value;
                triggerEvents(el);
                markMatched(recordId);
                return true;
            }
            markMissing(recordId);
            return false;
        };

        // 1. Reporter profile fields
        setTextValue('ContentPlaceHolder1_Name', name);
        setTextValue('ContentPlaceHolder1_txtCardID', idNumber);
        setTextValue('ContentPlaceHolder1_ucsAddress_txtAddress', reporterAddress);
        setTextValue('ContentPlaceHolder1_EMail', email);
        setTextValue('ContentPlaceHolder1_Phone', phone);
        selectRadioByLabel(nationality, 'nationality_radio');
        selectRadioByLabel(gender, 'gender_radio');

        // 2. Violation category -> wait for ASP.NET UpdatePanel postback -> select sub-item
        const categoryEl = document.getElementById('ContentPlaceHolder1_ddlViolationEventCategory');
        if (categoryEl) {
            if (violationCategoryCode) {
                const previousValue = categoryEl.value;
                const subSelectBefore = document.getElementById('ContentPlaceHolder1_TitleDropDownList');
                const waitForSubItemUpdate = new Promise((resolve) => {
                    let settled = false;
                    let observer = null;
                    let prm = null;
                    let endRequestHandler = null;

                    const finish = () => {
                        if (settled) {
                            return;
                        }
                        settled = true;
                        clearTimeout(timer);
                        if (observer) {
                            observer.disconnect();
                        }
                        if (prm && endRequestHandler && typeof prm.remove_endRequest === 'function') {
                            try {
                                prm.remove_endRequest(endRequestHandler);
                            } catch (_err) {}
                        }
                        resolve();
                    };

                    const timer = setTimeout(finish, 4000);

                    if (typeof Sys !== 'undefined' &&
                        Sys.WebForms &&
                        Sys.WebForms.PageRequestManager &&
                        typeof Sys.WebForms.PageRequestManager.getInstance === 'function') {
                        try {
                            prm = Sys.WebForms.PageRequestManager.getInstance();
                            if (prm && typeof prm.add_endRequest === 'function') {
                                endRequestHandler = () => finish();
                                prm.add_endRequest(endRequestHandler);
                            }
                        } catch (_err) {}
                    }

                    if (typeof MutationObserver !== 'undefined') {
                        const targetNode = (subSelectBefore && subSelectBefore.parentElement) || document.body;
                        if (targetNode) {
                            observer = new MutationObserver(() => {
                                const updatedSelect = document.getElementById('ContentPlaceHolder1_TitleDropDownList');
                                if (updatedSelect && updatedSelect.options && updatedSelect.options.length > 0) {
                                    finish();
                                }
                            });
                            observer.observe(targetNode, { childList: true, subtree: true });
                        }
                    }
                });

                categoryEl.value = violationCategoryCode;
                markMatched('ContentPlaceHolder1_ddlViolationEventCategory');
                if (previousValue !== violationCategoryCode) {
                    triggerEvents(categoryEl);
                    await waitForSubItemUpdate;
                }
            } else {
                markMatched('ContentPlaceHolder1_ddlViolationEventCategory');
            }
        } else {
            markMissing('ContentPlaceHolder1_ddlViolationEventCategory');
        }

        const subItemEl = document.getElementById('ContentPlaceHolder1_TitleDropDownList');
        if (violationSubItem) {
            selectOption(subItemEl, violationSubItem, true, 'ContentPlaceHolder1_TitleDropDownList');
        } else if (subItemEl) {
            markMatched('ContentPlaceHolder1_TitleDropDownList');
        } else {
            markMissing('ContentPlaceHolder1_TitleDropDownList');
        }

        // 3. Violation details
        setTextValue('ContentPlaceHolder1_Content', notes);

        const districtSelect =
            document.getElementById('ContentPlaceHolder1_uscPlace_ddlArea') ||
            document.querySelector('select[id*="uscPlace"]');
        selectOption(districtSelect, district, true, 'ContentPlaceHolder1_uscPlace_ddlArea');
        setTextValue('ContentPlaceHolder1_uscPlace_txtAddress', address);

        setTextValue('ContentPlaceHolder1_LicenseNo', platePrefix);
        setTextValue('ContentPlaceHolder1_LicenseNo2', plateSuffix);
        setTextValue('ContentPlaceHolder1_ViolationDate', violationDate);

        const areaSelect = document.getElementById('ContentPlaceHolder1_ViolationArea');
        selectOption(areaSelect, precinctArea, true, 'ContentPlaceHolder1_ViolationArea');

        const carTypeId = 'ContentPlaceHolder1_rblCarType_' + carTypeIndex;
        const carTypeEl = document.getElementById(carTypeId);
        if (carTypeEl) {
            carTypeEl.checked = true;
            triggerEvents(carTypeEl);
            markMatched(carTypeId);
        } else {
            markMissing(carTypeId);
        }

        // 4. Scroll smoothly to CAPTCHA input so the user can enter it manually (never solve CAPTCHA)
        const captchaEl = document.getElementById('ContentPlaceHolder1_txtCode');
        if (captchaEl) {
            if (typeof captchaEl.scrollIntoView === 'function') {
                captchaEl.scrollIntoView({ behavior: 'smooth', block: 'center' });
            }
            markMatched('ContentPlaceHolder1_txtCode');
        } else {
            markMissing('ContentPlaceHolder1_txtCode');
        }

        return JSON.stringify({ matchedIDs, missingIDs });
        """

        return PortalScriptPayload(script: script, arguments: arguments)
    }

    private static func formatViolationDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
