import AppKit
import DashCutCore
import Foundation
import SwiftUI

/// Parsed result returned by `ReportPortalAdapter` JavaScript helpers (`{ matchedIDs, missingIDs }`).
private struct PortalScriptExecutionReport: Decodable, Sendable {
    let matchedIDs: [String]
    let missingIDs: [String]
}

/// Embedded government portal submission workspace with guided autofill, file auto-feeding,
/// and post-submission Email verification reminders.
@MainActor
public struct PortalSubmitView: View {
    public let portal: any ReportPortalAdapter
    public let profile: ReporterProfile
    public let idNumber: String
    public let violationCase: ViolationCase
    public let exportResult: ExportResult?
    public let onMarkSubmitted: () -> Void

    @State private var controller = PortalWebController()
    @State private var hasLoadedInitialPage = false
    @State private var isRunningScript = false
    @State private var lastScriptActionTitle: String?
    @State private var lastScriptReport: PortalScriptExecutionReport?
    @State private var lastDebugJSON: String?
    @State private var scriptErrorMessage: String?
    @State private var copiedDebugConfirmation = false
    @State private var showEmailVerificationBanner = false
    @State private var hasMarkedSubmitted = false
    @State private var lastAlertMessage: String?

    public init(
        portal: any ReportPortalAdapter,
        profile: ReporterProfile,
        idNumber: String,
        violationCase: ViolationCase,
        exportResult: ExportResult?,
        onMarkSubmitted: @escaping () -> Void
    ) {
        self.portal = portal
        self.profile = profile
        self.idNumber = idNumber
        self.violationCase = violationCase
        self.exportResult = exportResult
        self.onMarkSubmitted = onMarkSubmitted
    }

    private var exportedFileCount: Int {
        controller.allExportedFileURLs.count
    }

    private var remainingFileCount: Int {
        controller.queuedFileURLs.count
    }

    private var totalExportedMB: Double {
        guard let bytes = exportResult?.totalBytes else { return 0 }
        return Double(bytes) / (1024.0 * 1024.0)
    }

    private var exceedsSizeLimit: Bool {
        totalExportedMB > portal.maxTotalSizeMB
    }

    public var body: some View {
        VStack(spacing: 0) {
            controlToolbar
            Divider()
            fileQueueBar
            Divider()
            reminderBanners
            if hasStatusBarContent {
                scriptFeedbackBar
                Divider()
            }
            browserStatusBar
            Divider()
            PortalWebView(controller: controller)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            controller.configureExportFiles(from: exportResult)
            controller.onJavaScriptAlert = { message in
                handleJavaScriptAlert(message)
            }
            if !hasLoadedInitialPage {
                hasLoadedInitialPage = true
                controller.load(url: portal.entryURL)
            }
        }
        .onChange(of: exportResult) { _, newValue in
            controller.configureExportFiles(from: newValue)
        }
    }

    // MARK: - Top Control Toolbar

    private var controlToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    scriptErrorMessage = nil
                    controller.load(url: portal.entryURL)
                } label: {
                    Label("開啟聲明頁", systemImage: "safari")
                }
                .keyboardShortcut("r", modifiers: .command)
                .help("重新載入聲明頁 (⌘R)")

                Button {
                    runAcceptStatementScript()
                } label: {
                    Label("1. 自動勾選同意", systemImage: "checkmark.square")
                }
                .disabled(isRunningScript)
                .keyboardShortcut("1", modifiers: [.command, .option])
                .help("自動勾選同意聲明 (⌥⌘1)")

                Button {
                    runAutoFillScript()
                } label: {
                    Label("2. 自動填入本案資料", systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRunningScript)
                .keyboardShortcut("2", modifiers: [.command, .option])
                .help("自動填入本案資料 (⌥⌘2)")

                Divider()
                    .frame(height: 20)

                Button {
                    copyDebugReportToPasteboard()
                } label: {
                    Label(
                        copiedDebugConfirmation ? "已複製除錯報告" : "複製除錯報告",
                        systemImage: copiedDebugConfirmation ? "checkmark" : "doc.on.clipboard"
                    )
                }
                .disabled(lastDebugJSON == nil)
                .help("複製最近一次自動填入的 matchedIDs / missingIDs JSON 報告")

                Button {
                    hasMarkedSubmitted = true
                    showEmailVerificationBanner = true
                    onMarkSubmitted()
                } label: {
                    Label(
                        hasMarkedSubmitted ? "已標記送出" : "標記已送出",
                        systemImage: hasMarkedSubmitted ? "checkmark.seal.fill" : "paperplane.fill"
                    )
                }
                .tint(hasMarkedSubmitted ? .green : .accentColor)
                .help("手動標記本案已送出並顯示 Email 驗證提醒")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    // MARK: - Auto-Feed File Queue Bar

    private var fileQueueBar: some View {
        @Bindable var bindableController = controller
        return HStack(spacing: 12) {
            Toggle(isOn: $bindableController.autoFeedEnabled) {
                Label("自動餵檔", systemImage: "doc.badge.arrow.up")
                    .font(.subheadline.weight(.medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("開啟後，點選網頁上的「選擇檔案」將自動帶入本案匯出影片與照片")

            Divider()
                .frame(height: 16)

            if exportResult != nil {
                HStack(spacing: 6) {
                    Image(systemName: remainingFileCount > 0 ? "tray.full" : "tray")
                        .foregroundStyle(remainingFileCount > 0 ? Color.accentColor : Color.secondary)
                    Text("佇列剩餘 \(remainingFileCount) / \(exportedFileCount) 檔")
                        .font(.subheadline.monospacedDigit())
                }

                HStack(spacing: 4) {
                    Image(systemName: exceedsSizeLimit ? "exclamationmark.triangle.fill" : "internaldrive")
                        .foregroundStyle(exceedsSizeLimit ? Color.red : Color.secondary)
                    Text(
                        String(
                            format: "總大小 %.1f / %.0f MB",
                            totalExportedMB,
                            portal.maxTotalSizeMB
                        )
                    )
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(exceedsSizeLimit ? Color.red : Color.primary)
                }
                .help(
                    exceedsSizeLimit
                        ? "附件總大小超過 \(Int(portal.maxTotalSizeMB)) MB 上限，請重新匯出壓縮後再上傳。"
                        : "符合機關 \(Int(portal.maxTotalSizeMB)) MB 附件上限。"
                )

                Button {
                    controller.resetFileQueue()
                } label: {
                    Label("重置餵檔佇列", systemImage: "arrow.counterclockwise")
                }
                .controlSize(.small)
                .disabled(exportedFileCount == 0 || remainingFileCount == exportedFileCount)
                .help("將本案所有匯出檔案重新放回自動餵檔佇列")
            } else {
                Label("尚未匯出本案佐證檔案，點選網頁上傳時將開啟檔案選擇器", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if isRunningScript {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("執行腳本中…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Reminder Banners

    private var reminderBanners: some View {
        VStack(spacing: 0) {
            // Persistent CAPTCHA manual entry reminder (never automate/bypass CAPTCHA)
            HStack(spacing: 8) {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundStyle(.orange)
                Text("提醒：自動填入完成後，請檢查欄位內容、手動輸入 4 碼圖形驗證碼並自行送出檢舉。")
                    .font(.callout)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.12))

            Divider()

            // Highlighted post-submission Email verification reminder
            if showEmailVerificationBanner {
                HStack(spacing: 10) {
                    Image(systemName: "envelope.badge.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("送出後請務必至 Email 收取驗證信並點擊確認連結，案件才會正式受理！")
                            .font(.callout.weight(.bold))
                            .foregroundStyle(.white)
                        if let lastAlertMessage, !lastAlertMessage.isEmpty {
                            Text("網站回應：\(lastAlertMessage)")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.red.gradient)

                Divider()
            }
        }
    }

    // MARK: - Script Result & Error Feedback Bar

    private var hasStatusBarContent: Bool {
        lastScriptReport != nil || scriptErrorMessage != nil || controller.lastNavigationError != nil
    }

    private var scriptFeedbackBar: some View {
        HStack(spacing: 10) {
            if let scriptErrorMessage {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                Text(scriptErrorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            } else if let navError = controller.lastNavigationError {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(.red)
                Text("網頁載入失敗：\(navError)")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            } else if let report = lastScriptReport {
                let actionLabel = lastScriptActionTitle ?? "自動腳本"
                let hasMissing = !report.missingIDs.isEmpty
                Image(systemName: hasMissing ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(hasMissing ? .orange : .green)
                Text("\(actionLabel)：已對應 \(report.matchedIDs.count) 項，未找到 \(report.missingIDs.count) 項")
                    .font(.caption.weight(.medium))
                if hasMissing {
                    Text("(\(report.missingIDs.joined(separator: ", ")))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    // MARK: - Slim Browser Navigation Bar

    private var browserStatusBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    controller.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("重新整理目前網頁")

                Image(systemName: "lock.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Text(controller.currentURL?.absoluteString ?? portal.entryURL.absoluteString)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 0)

                if !controller.pageTitle.isEmpty {
                    Text(controller.pageTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color(nsColor: .windowBackgroundColor))

            if controller.isLoading {
                ProgressView(value: controller.estimatedProgress, total: 1.0)
                    .progressViewStyle(.linear)
                    .frame(height: 2)
            }
        }
    }

    // MARK: - Actions

    private func runAcceptStatementScript() {
        let payload = portal.autoAcceptStatementScript()
        executeScript(payload, actionTitle: "自動勾選同意")
    }

    private func runAutoFillScript() {
        let normalizedID = idNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = portal.autoFillFormScript(
            profile: profile,
            idNumber: normalizedID.isEmpty ? nil : normalizedID,
            caseData: violationCase
        )
        executeScript(payload, actionTitle: "自動填入本案資料")
    }

    private func executeScript(_ payload: PortalScriptPayload, actionTitle: String) {
        guard !isRunningScript else { return }
        isRunningScript = true
        scriptErrorMessage = nil
        copiedDebugConfirmation = false

        Task { @MainActor in
            defer { isRunningScript = false }
            do {
                let rawJSON = try await controller.executeAsyncScript(payload)
                lastScriptActionTitle = actionTitle
                lastDebugJSON = rawJSON
                if let data = rawJSON.data(using: .utf8),
                   let parsed = try? JSONDecoder().decode(PortalScriptExecutionReport.self, from: data) {
                    lastScriptReport = parsed
                } else {
                    lastScriptReport = nil
                }
            } catch {
                scriptErrorMessage = "\(actionTitle)失敗：\(error.localizedDescription)"
            }
        }
    }

    private func copyDebugReportToPasteboard() {
        guard let lastDebugJSON else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(lastDebugJSON, forType: .string)
        copiedDebugConfirmation = true

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            copiedDebugConfirmation = false
        }
    }

    private func handleJavaScriptAlert(_ message: String) {
        lastAlertMessage = message
        let confirmationKeywords = [
            "成功", "完成", "收件", "受理", "驗證", "信箱", "Email", "email", "檢舉編號", "案件編號", "寄出", "送出"
        ]
        if confirmationKeywords.contains(where: { message.localizedCaseInsensitiveContains($0) }) {
            showEmailVerificationBanner = true
        }
    }
}
