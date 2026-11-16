// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

@main
struct NonGrataDashboardApp: App {
    @State private var model = AppModel(env: .live())
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        mainScene
            .onChange(of: scenePhase) { _, phase in
                // Leaving the app ends the reusable Face ID session: reads ask again on return.
                if phase == .background { model.env.keyStore.endSession() }
            }
            #if os(macOS)
            .defaultSize(width: 1100, height: 720)
            #endif
            .commands { AppCommands(model: model) }
    }

    /// On the Mac, one window: there is one `AppModel`, so a second window would show the same
    /// navigation and move along with the first.
    private var mainScene: some Scene {
        #if os(macOS)
        return Window(Text(verbatim: "NonGrata"), id: "main") { content }
        #else
        return WindowGroup { content }
        #endif
    }

    private var content: some View {
        RootView()
            .environment(model)
            .onOpenURL { model.handle(url: $0) }
    }
}

/// The menu bar on the Mac, and the same shortcuts on an iPad with a keyboard.
private struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            ShowPaneButton(model: model, title: "Settings…", pane: .settings, key: ",")
        }
        CommandGroup(after: .newItem) {
            Button("Connect a Worker…") { model.isAddingWorker = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(after: .toolbar) {
            RefreshButton(model: model)
            Divider()
            ShowPaneButton(model: model, title: "Home", pane: .home, key: "1")
            ShowPaneButton(model: model, title: "Banned", pane: .bans, key: "2")
            ShowPaneButton(model: model, title: "Activity", pane: .activity, key: "3")
        }
    }
}

// Views of their own: a view's body follows the model, so the items turn on and off with it.

private struct ShowPaneButton: View {
    let model: AppModel
    let title: LocalizedStringKey
    let pane: Pane
    let key: KeyEquivalent

    var body: some View {
        Button(title) { model.show(pane) }
            .keyboardShortcut(key, modifiers: .command)
            .disabled(!model.canShow(pane))
    }
}

private struct RefreshButton: View {
    let model: AppModel

    var body: some View {
        Button("Refresh") { Task { await model.refresh() } }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(model.currentSession?.isReady != true)
    }
}
