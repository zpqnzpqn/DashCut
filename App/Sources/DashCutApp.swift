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
        }

        Settings {
            SettingsView(
                settings: viewModel.settings,
                secretStore: viewModel.secretStore
            )
        }
    }
}
