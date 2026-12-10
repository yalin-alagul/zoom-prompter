import SwiftUI

@main
struct ZoomPrompterApp: App {
    @StateObject private var appModel = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: appModel)
        } label: {
            Image(systemName: appModel.isCapturing ? "waveform" : "captions.bubble")
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(model: appModel)
        }
    }
}

struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Button(model.isCapturing ? "Stop listening" : "Start listening") {
            model.toggle()
        }
        Button("Show prompter") {
            model.showPanel()
        }
        Divider()
        SettingsLink {
            Text("Settings…")
        }
        Divider()
        Button("Quit Zoom Prompter") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
