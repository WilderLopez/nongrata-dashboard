// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// The first screen of a Worker, built around what people open the app for: a support code to
/// look up, whether blocking is on, and what was blocked lately.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.usesSidebar) private var usesSidebar
    let session: WorkerSession

    @State private var code = ""
    @State private var recent: [DeviceActivity] = []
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
        @Bindable var model = model
        List {
            if session.isDemo { demoBanner }
            if model.workerRefs.count > 1 { WorkerPickerRow() }
            supportCodeSection
            switch session.appsState {
            case .failed(let message):
                ErrorBanner(message: message) { Task { await session.loadApps(force: true) } }
            case .loaded where session.apps.isEmpty:
                ContentUnavailableView("No Apps", systemImage: "app.dashed",
                                       description: Text("This Worker has no app configured. Set HASH_PREFIX_<APP> and deploy it again."))
            default:
                if let app = session.currentApp {
                    statusSection(app)
                    actionsSection
                    recentSection(app)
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
        .task(id: LoadKey(app: session.currentApp?.name, change: session.changeCount)) { await load() }
        .refreshable {
            await session.loadApps(force: true)
            await load()
        }
    }

    // MARK: Sections

    private var demoBanner: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "theatermasks")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Demo mode").fontWeight(.medium)
                    Text("Sample data. Nothing is sent anywhere.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("End") { model.endDemo() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var supportCodeSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "person.text.rectangle")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Support code", text: $code, prompt: Text(verbatim: "7F3A9C21"))
                    .font(.system(.title3, design: .monospaced))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    .keyboardType(.asciiCapable)
                    .submitLabel(.search)
                    #endif
                    .onSubmit(lookUp)
                Button(action: lookUp) {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(.borderless)
                .disabled(normalizedCode == nil)
                .accessibilityLabel("Look up this support code")
            }
            .padding(.vertical, 4)
        } header: {
            Text("Find a device")
        } footer: {
            Text("Type the 8-character support code from the user’s “access suspended” screen to see that device and unban it.")
        }
    }

    @ViewBuilder
    private func statusSection(_ app: AppEntry) -> some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: modeSymbol(app.enforce))
                    .font(.title)
                    .foregroundStyle(modeColor(app.enforce))
                    .frame(width: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(modeTitle(app.enforce)).font(.headline)
                    Text(modeDetail(app.enforce))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            LabeledContent {
                switch app.devicecheck {
                case true?: Text("On")
                case false?: Text("Off").foregroundStyle(.orange)
                case nil: Text("Unknown").foregroundStyle(.secondary)
                }
            } label: {
                Label("Apple DeviceCheck", systemImage: "apple.logo")
            }
        } header: {
            Text("Status")
        } footer: {
            if app.devicecheck == false {
                Text("Without DeviceCheck a ban does not survive erasing the device.")
            }
        }
    }

    private var actionsSection: some View {
        Section {
            SectionLink(section: .bans, destination: .bans) {
                LabeledContent {
                    if let banCount { Text(banCountText(banCount)) }
                } label: {
                    Label("Banned", systemImage: "nosign")
                }
            }
            SectionLink(section: .activity, destination: .activity) {
                Label("Activity", systemImage: "clock.arrow.circlepath")
            }
            NavigationLink(value: Destination.identifier) {
                Label(session.canModify ? "Ban or look up an identifier" : "Look up an identifier", systemImage: "magnifyingglass")
            }
        }
    }

    @ViewBuilder
    private func recentSection(_ app: AppEntry) -> some View {
        Section {
            if isLoading && recent.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }
            } else if let error {
                ErrorBanner(message: error) { Task { await load() } }
            } else if recent.isEmpty {
                Label("Nothing blocked in the last 30 days.", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(recent) { device in
                    if let ref = device.latest.ref {
                        NavigationLink(value: Destination.device(ref: ref)) { CheckRow(check: device.latest, count: device.count) }
                    } else {
                        CheckRow(check: device.latest)
                    }
                }
            }
        } header: {
            Text("Recently blocked")
        } footer: {
            if app.enforce == false {
                Text("In observation mode these devices were let in. This is what blocking would have stopped.")
            } else if !recent.isEmpty {
                Text("Tap a device to see its history or unban it.")
            }
        }
    }

    // MARK: Words

    private func modeSymbol(_ enforce: Bool?) -> String {
        switch enforce {
        case true?: "checkmark.shield.fill"
        case false?: "eye.fill"
        case nil: "questionmark.circle"
        }
    }

    private func modeColor(_ enforce: Bool?) -> Color {
        switch enforce {
        case true?: .green
        case false?: .orange
        case nil: .secondary
        }
    }

    private func modeTitle(_ enforce: Bool?) -> LocalizedStringKey {
        switch enforce {
        case true?: "Blocking is on"
        case false?: "Observation mode"
        case nil: "Mode unknown"
        }
    }

    private func modeDetail(_ enforce: Bool?) -> LocalizedStringKey {
        switch enforce {
        case true?: "Banned devices see the suspended screen."
        case false?: "Everyone is let in. Blocks are only recorded."
        case nil: "This Worker does not report its mode."
        }
    }

    private func banCountText(_ count: BanCount) -> String {
        switch count {
        case .exact(let n): n.formatted()
        case .atLeast(let n): "\(n.formatted())+"
        }
    }

    // MARK: Actions

    private var normalizedCode: String? { SupportCode.normalize(code) }

    private func lookUp() {
        guard let ref = normalizedCode else { return }
        code = ""
        model.path.append(.device(ref: ref))
    }

    private func load() async {
        guard let app = session.currentApp?.name else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            async let checks = session.client.checks(app: app, blocked: true, limit: 100)
            async let bans = session.client.bans(app: app, limit: 100)
            recent = Array(try await checks.items.groupedByDevice().prefix(5))
            let page = try await bans
            banCount = page.nextCursor == nil ? .exact(page.items.count) : .atLeast(page.items.count)
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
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

/// Which Worker the app shows, when this device has more than one.
struct WorkerPickerRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Picker(selection: $model.selectedWorker) {
            ForEach(model.workerRefs, id: \.self) { ref in
                Text(model.title(of: ref)).tag(Optional(ref))
            }
        } label: {
            Label("Worker", systemImage: "server.rack")
        }
        .pickerStyle(.menu)
    }
}
