import AppKit
import DashCutCore
import SwiftUI
import WebKit

/// Main 3-column macOS workspace hosting the Media Sidebar, Center Stage
/// (Timeline / Annotation Canvas / Portal Submit), and Right Case Inspector.
@MainActor
struct MainWorkspaceView: View {
    @Bindable var viewModel: WorkspaceViewModel

    @State private var isInspectorVisible: Bool = true
    @State private var isSidebarVisible: Bool = true
    @State private var showNewCaseConfirmation: Bool = false
    @State private var keyDownMonitor: Any?

    var body: some View {
        HSplitView {
            if isSidebarVisible {
                MediaSidebarView(
                    clips: viewModel.clips,
                    capturedFrames: viewModel.capturedFrames,
                    frameImages: viewModel.frameImages,
                    selectedClipID: viewModel.selectedClipID,
                    selectedFrameID: viewModel.selectedFrameID,
                    isImportingVideos: viewModel.isImportingVideos,
                    onImportVideosButton: {
                        viewModel.presentImportPanel()
                    },
                    onDropVideoURLs: { urls in
                        Task { @MainActor in
                            await viewModel.importVideos(urls: urls)
                        }
                    },
                    onSelectClip: { clip in
                        viewModel.selectClip(clip)
                    },
                    onMoveClips: { source, destination in
                        viewModel.moveClips(fromOffsets: source, toOffset: destination)
                    },
                    onRemoveClip: { id in
                        viewModel.removeClip(id: id)
                    },
                    onSelectFrame: { frame in
                        viewModel.selectCapturedFrame(frame)
                    },
                    onRemoveFrame: { id in
                        viewModel.removeCapturedFrame(id: id)
                    }
                )
                .frame(minWidth: 210, idealWidth: 245, maxWidth: 320)
            }

            centerStageView
                .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)

            if isInspectorVisible {
                CaseInspectorView(
                    violationCase: $viewModel.violationCase,
                    exportOptions: $viewModel.exportOptions,
                    portal: viewModel.activePortal,
                    availablePortals: viewModel.availablePortals,
                    locationPresets: viewModel.settings.locationPresets,
                    violationPresets: viewModel.settings.violationPresets,
                    recentAddresses: viewModel.settings.recentAddresses,
                    lastMapCoordinate: $viewModel.lastMapCoordinate,
                    isExporting: viewModel.isExporting,
                    exportProgress: viewModel.exportProgress,
                    lastExportResult: viewModel.lastExportResult,
                    onSelectPortal: { portalID in
                        viewModel.selectPortal(portalID)
                    },
                    onAutoResolveAddress: {
                        viewModel.autoResolveAddress()
                    },
                    onExport: {
                        viewModel.exportCurrentCase()
                    },
                    onCopySummary: {
                        viewModel.copySummaryToClipboard()
                    },
                    onRevealInFinder: {
                        viewModel.revealExportInFinder()
                    },
                    onProceedToSubmit: {
                        viewModel.proceedToSubmit()
                    }
                )
                .frame(minWidth: 300, idealWidth: 340, maxWidth: 420)
            }
        }
        .onAppear {
            installKeyDownMonitor()
        }
        .onDisappear {
            removeKeyDownMonitor()
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isSidebarVisible.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .help(isSidebarVisible ? "隱藏左側媒體清單 (⌥⌘S)" : "顯示左側媒體清單 (⌥⌘S)")
            }

            ToolbarItem(placement: .principal) {
                Picker("作業步驟", selection: $viewModel.activeStep) {
                    ForEach(WorkflowStep.allCases) { step in
                        Text(step.title).tag(step)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 340)
                .help("切換作業步驟：① 剪輯抓圖 (⌘1) · ② 圖片加工 (⌘2) · ③ 送出檢舉 (⌘3)")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                statusOrErrorPill

                Button {
                    requestNewCase()
                } label: {
                    Label("開新案", systemImage: "doc.badge.plus")
                }
                .help("清空目前案件並建立新案件 (⌘N)")

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isInspectorVisible.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .help(isInspectorVisible ? "隱藏右側案件表單 (⌥⌘I)" : "顯示右側案件表單 (⌥⌘I)")
            }
        }
        .onChange(of: viewModel.activeStep) { oldStep, newStep in
            // Give the embedded portal webview generous width when moving to step 3,
            // and restore the inspector when returning to editing steps.
            if newStep == .portal {
                isInspectorVisible = false
            } else if oldStep == .portal {
                isInspectorVisible = true
            }
        }
        .confirmationDialog(
            "確定要開啟新案件嗎？",
            isPresented: $showNewCaseConfirmation,
            titleVisibility: .visible
        ) {
            Button("開啟新案件", role: .destructive) {
                viewModel.startNewCase()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("將會清空目前的影片片段、未匯出的截圖標註與表單內容，但會保留檢舉人個資、常用範本與上次地圖位置。")
        }
    }

    // MARK: - Center Stage

    @ViewBuilder
    private var centerStageView: some View {
        switch viewModel.activeStep {
        case .timeline:
            VideoTimelineView(
                player: viewModel.player,
                clips: viewModel.clips,
                capturedFrames: viewModel.capturedFrames,
                currentTime: $viewModel.currentTime,
                totalDuration: viewModel.totalDuration,
                trimStart: $viewModel.trimStart,
                trimEnd: $viewModel.trimEnd,
                pausedPreviewImage: viewModel.pausedPreviewImage,
                isExtractingFrame: viewModel.isExtractingFrame,
                onSeek: { time in
                    viewModel.seek(to: time)
                },
                onStepFrames: { delta in
                    viewModel.stepFrames(delta)
                },
                onTogglePlayPause: {
                    viewModel.togglePlayPause()
                },
                onSetTrimStart: {
                    viewModel.setTrimStartToCurrent()
                },
                onSetTrimEnd: {
                    viewModel.setTrimEndToCurrent()
                },
                onCaptureFrame: {
                    viewModel.captureCurrentFrame()
                },
                onSelectCapturedFrame: { frame in
                    viewModel.selectCapturedFrame(frame)
                },
                onImportVideos: {
                    viewModel.presentImportPanel()
                }
            )

        case .canvas:
            AnnotationCanvasView(
                frame: viewModel.selectedFrame,
                sourceImage: viewModel.selectedFrameImage,
                editState: $viewModel.selectedFrameEditState,
                canUndo: viewModel.canUndoSelectedFrame,
                canRedo: viewModel.canRedoSelectedFrame,
                timestampPreviewText: viewModel.selectedFrameTimestampPreviewText,
                defaultTimestampDate: viewModel.selectedFrame?.capturedDate ?? viewModel.violationCase.violationDate,
                onCommitEdit: { newState in
                    viewModel.commitFrameEdit(newState)
                },
                onUndo: {
                    viewModel.undoFrameEdit()
                },
                onRedo: {
                    viewModel.redoFrameEdit()
                }
            )

        case .portal:
            PortalSubmitView(
                portal: viewModel.activePortal,
                profile: viewModel.settings.reporterProfile,
                idNumber: viewModel.reporterIDNumber,
                violationCase: viewModel.violationCase,
                exportResult: viewModel.lastExportResult,
                onMarkSubmitted: {
                    viewModel.markCurrentCaseSubmitted()
                }
            )
        }
    }

    // MARK: - Toolbar Status / Error Pill

    @ViewBuilder
    private var statusOrErrorPill: some View {
        if let errorMessage = viewModel.errorMessage {
            Button {
                viewModel.dismissError()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(errorMessage)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 240, alignment: .leading)
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.red.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(errorMessage)
        } else if let statusMessage = viewModel.statusMessage {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(statusMessage)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 220, alignment: .leading)
            }
            .font(.caption)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.green.opacity(0.12), in: Capsule())
        }
    }

    // MARK: - Local Key Monitor (Sidebar Delete)

    private func installKeyDownMonitor() {
        guard keyDownMonitor == nil else { return }
        let vm = viewModel
        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keyCode = event.keyCode
            let modifierFlags = event.modifierFlags
            let handled = MainActor.assumeIsolated { () -> Bool in
                // Ignore key events while typing in text inputs or interacting with WKWebView.
                if Self.isTextInputOrWebViewFocused() {
                    return false
                }

                // Only handle Backspace (51) or Forward Delete (117) without modifier keys.
                let isDeleteKey = keyCode == 51 || keyCode == 117
                let hasModifiers = !modifierFlags.intersection([.command, .option, .control]).isEmpty
                guard isDeleteKey, !hasModifiers else {
                    return false
                }

                // Never delete a captured frame while on .canvas (⌫/⌦ belongs to canvas annotations).
                // Allow deleting a selected sidebar clip or frame only while on .timeline.
                guard vm.activeStep == .timeline else {
                    return false
                }

                return vm.deleteSelectedSidebarItem()
            }
            return handled ? nil : event
        }
    }

    private func removeKeyDownMonitor() {
        if let monitor = keyDownMonitor {
            NSEvent.removeMonitor(monitor)
            keyDownMonitor = nil
        }
    }

    private static func isTextInputOrWebViewFocused() -> Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        if responder is NSTextView || responder is NSTextField || responder is WKWebView {
            return true
        }
        if let view = responder as? NSView {
            var current: NSView? = view
            while let candidate = current {
                if candidate is WKWebView || candidate is NSTextView {
                    return true
                }
                current = candidate.superview
            }
        }
        return false
    }

    // MARK: - Helpers

    private func requestNewCase() {
        let hasWork = !viewModel.clips.isEmpty
            || !viewModel.capturedFrames.isEmpty
            || !viewModel.violationCase.licensePlate.isEmpty
            || !viewModel.violationCase.address.isEmpty
        if hasWork {
            showNewCaseConfirmation = true
        } else {
            viewModel.startNewCase()
        }
    }
}
