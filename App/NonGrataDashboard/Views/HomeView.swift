// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// The first screen of a Worker, built around what people open the app for: find a device by
/// its support code or install ID, and see what was blocked lately.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.usesSidebar) private var usesSidebar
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

    private enum BanCount: Equatable {
        case exact(Int), atLeast(Int)
    }

    private struct LoadKey: Hashable {
        var app: String?
        var change: Int
    }

    var body: some View {
        List {
            if session.isDemo { sampleDataBanner }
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
        .task(id: LoadKey(app: session.currentApp?.name, change: session.changeCount)) { await load() }
        .refreshable {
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
            Button("End") { model.endDemo() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private var findSection: some View {
        Section {
            HStack {
                TextField("Support code or install ID", text: $query)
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
                    Button {
                        Task { await find() }
                    } label: {
                        Image(systemName: "arrow.right.circle.fill").font(.title2)
                    }
                    .buttonStyle(.borderless)
                    .disabled(trimmedQuery.isEmpty || session.currentApp == nil)
                    .accessibilityLabel("Find")
                }
            }
            if let findError {
                Label(findError, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Find a device")
        } footer: {
            Text("The 8-character code on the user’s suspended screen, or their install ID.")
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
        if let ref = SupportCode.normalize(value) {
            open(.device(ref: ref))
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

/// Whether the app blocks, in one line. Observation mode and a missing DeviceCheck key are the
/// cases worth a word.
private struct ModeRow: View {
    let app: AppEntry

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                switch app.enforce {
                case true?: Text("Blocking is on")
                case false?: Text("Observation mode: blocks are only recorded")
                case nil: Text("Mode unknown")
                }
                if app.devicecheck == false {
                    Text("Without DeviceCheck a ban does not survive erasing the device.")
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
                Picker("App", selection: Binding(
                    get: { session.currentApp?.name },
                    set: { session.selectedApp = $0 }
                )) {
                    ForEach(session.apps) { app in
                        Text(verbatim: app.name).tag(Optional(app.name))
                    }
                }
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
