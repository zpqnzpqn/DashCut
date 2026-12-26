import DashCutCore
import SwiftUI

@main
struct DashCutApp: App {
    @State private var viewModel = WorkspaceViewModel()

    var body: some Scene {
        WindowGroup("DashCut") {
            MainWorkspaceView(viewModel: viewModel)
                .frame(minWidth: 1080, minHeight: 680)
        }
        .defaultSize(width: 1400, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("開新案") {
                    viewModel.startNewCase()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("匯入影片…") {
                    viewModel.presentImportPanel()
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            CommandGroup(replacing: .undoRedo) {
                Button("復原標註") {
                    viewModel.undoFrameEdit()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(viewModel.activeStep != .canvas || !viewModel.canUndoSelectedFrame)

                Button("重做標註") {
                    viewModel.redoFrameEdit()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(viewModel.activeStep != .canvas || !viewModel.canRedoSelectedFrame)
            }

            CommandMenu("作業流程") {
                Button("① 剪輯抓圖") {
                    viewModel.activeStep = .timeline
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("② 圖片加工") {
                    viewModel.activeStep = .canvas
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("③ 送出檢舉") {
                    viewModel.activeStep = .portal
                }
                .keyboardShortcut("3", modifiers: .command)

                Divider()

                Button("匯出案件檔案") {
                    viewModel.exportCurrentCase()
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(viewModel.isExporting)

                Button("一鍵複製檢舉摘要") {
                    viewModel.copySummaryToClipboard()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView(
                settings: viewModel.settings,
                secretStore: viewModel.secretStore
            )
        }
    }
}
