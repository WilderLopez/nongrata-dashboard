// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

@main
struct NonGrataDashboardApp: App {
    @State private var model = AppModel(env: .live())
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { model.handle(url: $0) }
        }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app ends the reusable Face ID session: reads ask again on return.
            if phase == .background { model.env.keyStore.endSession() }
        }
        #if os(macOS)
        .defaultSize(width: 1100, height: 720)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Connect a Worker…") { model.isAddingWorker = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
        }
        #endif
    }
}
