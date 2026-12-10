import SwiftUI

@main
struct ZoomPrompterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appModel = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: appModel)
        } label: {
            Image(systemName: appModel.isCapturing ? "waveform" : "captions.bubble")
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(settings: appModel.settings, referenceLibrary: appModel.referenceLibrary)
        }
    }
}

/// Shows the prompter panel as soon as the app launches, so a menu-bar-only
/// app doesn't feel like it "did nothing".
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.showPanel()
    }
}

struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Button(model.isCapturing ? "Stop listening" : "Start listening") {
            model.toggle()
        }
        .disabled(model.isChangingCapture)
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
