// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// The first screen of a Worker, built around what people open the app for: find a device by
/// its support code or install ID, and see what was blocked lately.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.usesSidebar) private var usesSidebar
    @Environment(\.dynamicTypeSize) private var typeSize
    let session: WorkerSession

    @State private var query = ""
    @FocusState private var isQueryFocused: Bool
    @State private var isFinding = false
    @State private var findError: String?
    @State private var recent: [DeviceActivity] = []
    /// The app `recent` and `banCount` belong to.
    @State private var loadedApp: String?
    @State private var banCount: BanCount?
    @State private var error: String?
    @State private var isLoading = false
    @State private var isBanning = false

    private enum BanCount: Equatable {
        case exact(Int), atLeast(Int)
    }

    private struct LoadKey: Hashable {
        var app: String?
        var change: Int
    }

    var body: some View {
        Form {
            if session.isDemo { sampleDataBanner }
            if !usesSidebar { whereSection }
            findSection
            switch session.appsState {
            case .failed(let message):
                ErrorBanner(message: message) { Task { await session.loadApps(force: true) } }
            case .loaded where session.apps.isEmpty:
                ContentUnavailableView("No Apps", systemImage: "app.dashed",
                                       description: Text("This Worker has no app configured. Set HASH_PREFIX_<APP> and deploy it again."))
            default:
                if let app = session.currentApp {
                    recentSection(app)
                    linksSection
                } else {
                    HStack { ProgressView(); Text("Loading…").foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
        // Home is for typing a support code: on the Mac, keys typed at once land in the field.
        // Not on a touch screen, where it would raise the keyboard over the list.
        .defaultFocus($isQueryFocused, true)
        #endif
        .navigationTitle(session.currentApp?.name ?? String(localized: "NonGrata"))
        .appSwitcher(session)
        .toolbar {
            if !usesSidebar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink(value: Destination.settings) {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        }
        .hidesKeyboard { isQueryFocused = false }
        .sheet(isPresented: $isBanning) { BanSheet(session: session) }
        .task(id: LoadKey(app: session.currentApp?.name, change: session.changeCount)) { await load() }
        .refreshes {
            await session.loadApps(force: true)
            await load()
        }
    }

    // MARK: Sections

    private var sampleDataBanner: some View {
        HStack {
            Label("Sample data. Nothing is sent anywhere.", systemImage: "tray.full")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Exit") { model.endDemo() }
                .buttonStyle(.bordered)
                .accessibilityLabel("Exit Sample Data")
        }
    }

    /// Without a sidebar, which app and which Worker the screens are of: the menu under the large
    /// title does not show that it is one, and the title names only the app.
    @ViewBuilder
    private var whereSection: some View {
        let showsWorker = model.workerRefs.count > 1
        if session.hasSeveralApps || showsWorker {
            Section {
                if session.hasSeveralApps {
                    AppPicker(session: session)
                }
                if showsWorker {
                    LabeledContent("Worker") {
                        Text(verbatim: session.title)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }

    private var findSection: some View {
        Section {
            HStack {
                // At the accessibility sizes the long prompt shrinks to fit: say it shorter.
                TextField(text: $query, prompt: typeSize.isAccessibilitySize ? Text("Code or ID") : Text("Support code or install ID")) {
                    Text("Support code or install ID")
                }
                // A Mac form would show the label beside the prompt; VoiceOver still reads it.
                .labelsHidden()
                .font(.system(.body, design: .monospaced))
                .focused($isQueryFocused)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.characters)
                .keyboardType(.asciiCapable)
                .submitLabel(.search)
                #endif
                .onSubmit { Task { await find() } }
                .onChange(of: query) { findError = nil }
                if isFinding {
                    ProgressView()
                } else {
                    GoButton(label: "Find") { Task { await find() } }
                        .disabled(trimmedQuery.isEmpty || session.currentApp == nil)
                }
            }
            if let findError {
                ErrorBanner(message: findError)
            }
        } header: {
            Text("Find a device")
        } footer: {
            Text("The 8-character code a banned user sees in your app, or their install ID.")
        }
    }

    @ViewBuilder
    private func recentSection(_ app: AppEntry) -> some View {
        Section {
            ModeRow(app: app)
            if isLoading && recent.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else if let error {
                ErrorBanner(message: error) { Task { await load() } }
            } else if recent.isEmpty {
                Text("Nothing blocked in the last 30 days.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(recent) { device in
                    if let ref = device.latest.ref {
                        NavigationLink(value: Destination.device(ref: ref)) { BlockedDeviceRow(device: device) }
                            .contextMenu {
                                Button("Copy Support Code", systemImage: "doc.on.doc") { Clipboard.copy(ref) }
                            }
                    } else {
                        BlockedDeviceRow(device: device)
                    }
                }
            }
        } header: {
            Text("Recently blocked")
        }
    }

    private var linksSection: some View {
        Section {
            if !usesSidebar {
                NavigationLink(value: Destination.bans) {
                    LabeledContent {
                        if let banCount { Text(banCountText(banCount)) }
                    } label: {
                        Label("Banned", systemImage: "nosign")
                    }
                }
                NavigationLink(value: Destination.activity) {
                    Label("Activity", systemImage: "clock.arrow.circlepath")
                }
            }
            NavigationLink(value: Destination.identifier) {
                Label("Look Up an Identifier", systemImage: "magnifyingglass")
            }
            if session.canModify {
                // Banning starts from an identifier, not from a device on screen: without this
                // row its only door is the "+" of the Banned list.
                Button("Ban Someone…", systemImage: "person.crop.circle.badge.xmark") { isBanning = true }
            }
        }
    }

    private func banCountText(_ count: BanCount) -> String {
        switch count {
        case .exact(let n): n.formatted()
        case .atLeast(let n): "\(n.formatted())+"
        }
    }

    // MARK: Actions

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A support code opens its device. Anything else is an install ID (or its hash): the Worker
    /// hashes it, and the hash gives the support code.
    private func find() async {
        let value = trimmedQuery
        guard !value.isEmpty, let app = session.currentApp?.name, !isFinding else { return }
        isQueryFocused = false
        // A code read out over the phone comes with spaces or a dash, or a character more or
        // less. Hashed as an install ID it would open another device, under another code. An
        // install ID is a UUID: 32 hex characters at least.
        let compact = value.filter { !$0.isWhitespace && $0 != "-" }
        if compact.count < 32, compact.allSatisfy(\.isHexDigit) {
            if let ref = SupportCode.normalize(compact) {
                open(.device(ref: ref))
            } else {
                findError = String(localized: "A support code has 8 characters (digits and A to F). This one has \(compact.count).")
            }
            return
        }
        if value.count == 8 {
            findError = String(localized: "A support code has 8 characters, digits and A to F.")
            return
        }
        if let ref = SupportCode.ref(installHash: value.lowercased()) {
            open(.device(ref: ref, installHash: value.lowercased()))
            return
        }
        isFinding = true
        defer { isFinding = false }
        do {
            let found = try await session.client.lookup(app: app, kind: .install, identifier: .value(value))
            guard let ref = SupportCode.ref(installHash: found.hash) else { throw AdminError.invalidResponse }
            open(.device(ref: ref, installHash: found.hash))
        } catch is CancellationError {
        } catch {
            findError = ErrorText.message(for: error)
        }
    }

    private func open(_ destination: Destination) {
        query = ""
        findError = nil
        model.path.append(destination)
    }

    private func load() async {
        guard let app = session.currentApp?.name else { return }
        if app != loadedApp {
            // Another app: its devices are not the ones on screen.
            recent = []
            banCount = nil
            loadedApp = app
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await session.client.checks(app: app, blocked: true, limit: 100)
            recent = Array(page.items.groupedByDevice().prefix(5))
            if !usesSidebar {
                let bans = try await session.client.bans(app: app, limit: 100)
                // Devices, not hashes: a device banned by three identifiers counts once.
                let count = bans.items.groupedByDevice().count
                banCount = bans.nextCursor == nil ? .exact(count) : .atLeast(count)
            }
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}

/// Whether the app blocks, in one line. Blocking turned off (with how to turn it on) and a
/// missing DeviceCheck key are the cases worth a word.
private struct ModeRow: View {
    let app: AppEntry

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                switch app.enforce {
                case true?: Text("Blocking is on")
                case false?:
                    Text("Blocking is off")
                    // The Worker's variable, as the Worker reads it (`/apps` lowercases the suffix).
                    let variable = Text(verbatim: "ENFORCE_\(app.name.uppercased())")
                        .font(.system(.caption, design: .monospaced))
                    Text("Banned devices still get in and are only recorded. To block, set \(variable) to true in the Worker and deploy it again.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case nil: Text("Mode unknown")
                }
                if app.devicecheck == false {
                    Text("Apple’s DeviceCheck is not set up: erasing the device removes its ban.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            switch app.enforce {
            case true?: Image(systemName: "checkmark.shield.fill").foregroundStyle(.green)
            case false?: Image(systemName: "eye.fill").foregroundStyle(.orange)
            case nil: Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
            }
        }
    }
}

/// A menu under the title to switch app, only when the Worker has more than one.
private struct AppSwitcher: ViewModifier {
    let session: WorkerSession

    func body(content: Content) -> some View {
        if session.hasSeveralApps {
            content.toolbarTitleMenu {
                AppPicker(session: session)
                    .pickerStyle(.inline)
            }
        } else {
            content
        }
    }
}

extension View {
    func appSwitcher(_ session: WorkerSession) -> some View {
        modifier(AppSwitcher(session: session))
    }
}
