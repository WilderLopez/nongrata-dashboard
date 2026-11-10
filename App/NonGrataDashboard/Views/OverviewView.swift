// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// One app at a glance: blocking or observation mode, DeviceCheck, and the latest blocked checks.
struct OverviewView: View {
    let session: WorkerSession
    let app: String

    @State private var recent: [Check] = []
    @State private var error: String?
    @State private var isLoading = false

    private var entry: AppEntry? { session.apps.first { $0.name == app } }

    var body: some View {
        List {
            Section("Configuration") {
                modeRow
                deviceCheckRow
            }
            Section {
                if isLoading && recent.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let error {
                    ErrorBanner(message: error) { Task { await load() } }
                } else if recent.isEmpty {
                    Text("No blocked checks in the last 30 days.").foregroundStyle(.secondary)
                } else {
                    ForEach(recent) { CheckRow(check: $0) }
                }
            } header: {
                Text("Recent blocked checks")
            } footer: {
                if entry?.enforce == false {
                    Text("In observation mode these devices were let in; this is what would have been blocked.")
                }
            }
        }
        .navigationTitle(app)
        .task(id: session.changeCount) { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private var modeRow: some View {
        switch entry?.enforce {
        case true?:
            LabeledContent {
                Text("Blocking")
            } label: {
                Label("Mode", systemImage: "hand.raised.fill").foregroundStyle(.primary)
            }
            .accessibilityHint("Blocked devices see the suspended screen.")
        case false?:
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent {
                    Text("Observation").foregroundStyle(.orange)
                } label: {
                    Label("Mode", systemImage: "eye")
                }
                Text("The Worker lets every device in and only records what it would block.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        case nil:
            LabeledContent("Mode") { Text("Unknown").foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder
    private var deviceCheckRow: some View {
        LabeledContent {
            switch entry?.devicecheck {
            case true?: Text("Configured")
            case false?: Text("Not configured").foregroundStyle(.orange)
            case nil: Text("Unknown").foregroundStyle(.secondary)
            }
        } label: {
            Label("DeviceCheck", systemImage: "apple.logo")
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            recent = try await session.client.checks(app: app, blocked: true, limit: 10).items
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}

/// One row of `check_log`.
struct CheckRow: View {
    let check: Check

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: check.blocked ? "nosign" : "checkmark.circle")
                .foregroundStyle(check.blocked ? .red : .green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    if let ref = check.ref {
                        CodeText(text: ref, font: .system(.body, design: .monospaced))
                    }
                    if let intent = check.intent {
                        Badge(text: LocalizedStringKey(intent))
                    }
                }
                HStack(spacing: 10) {
                    Text(check.blocked ? "Blocked" : "Allowed")
                    if check.matched { Text("Matched the list") }
                    switch check.bit0 {
                    case true?: Text("DeviceCheck bit set")
                    case false?: Text("DeviceCheck bit clear")
                    case nil: EmptyView()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            WhenText(date: check.createdAt)
        }
        .accessibilityElement(children: .combine)
        .contextMenu {
            if let ref = check.ref {
                Button("Copy Support Code", systemImage: "doc.on.doc") { Clipboard.copy(ref) }
            }
        }
    }
}
