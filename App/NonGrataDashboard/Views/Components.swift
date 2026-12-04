// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// User-facing text for every error the kit can throw: what happened and, where there is one,
/// the next step. The Worker's own `error` strings are English and terse, so the ones a person
/// can run into get a sentence of their own and the rest are shown after an explanation.
enum ErrorText {
    static func message(for error: any Error) -> String {
        switch error {
        case let error as AdminError: return message(for: error)
        case let error as SigningKeyError: return message(for: error)
        case let error as PairingError: return message(for: error)
        case let error as PairingLink.Failure: return message(for: error)
        case is SecretStorageError:
            return String(localized: "Could not read the Keychain. Unlock the device and try again.")
        case is CancellationError:
            return String(localized: "Cancelled.")
        default:
            return error.localizedDescription
        }
    }

    static func message(for error: AdminError) -> String {
        switch error {
        case .badRequest("value is a hash"):
            // The forms send a pasted hash as a hash; this is for whatever still gets there.
            return String(localized: "That is a hash, not the identifier itself.")
        case .badRequest("invalid value"):
            return String(localized: "The Worker did not accept that value. Check that you typed or pasted all of it, and nothing else.")
        case .badRequest("app not configured"):
            return String(localized: "This app is no longer set up in the Worker. Refresh to load the current apps.")
        case .badRequest(let reason):
            return String(localized: "The Worker rejected the request: \(reason)")
        case .invalidPairing:
            return String(localized: "This pairing link is no longer valid: it expired, was already used, or was cancelled. Create a new one with pnpm ng pair.")
        case .unauthorized:
            // Never a pairing that waits for approval: there a 401 becomes `PairingError.rejected`.
            return String(localized: "This Worker no longer accepts this device. It was probably revoked. Remove the Worker in Settings, then pair again.")
        case .clockSkew(let serverTime):
            let minutes = max(1, Int((abs(serverTime.timeIntervalSinceNow) / 60).rounded()))
            return String(localized: "This device’s clock is \(minutes) minutes away from the Worker’s. Turn on Set Automatically in the date and time settings, then try again.")
        case .forbidden:
            return String(localized: "This device has read-only access. To ban or unban, ask an administrator to pair it again as admin.")
        case .notFound:
            return String(localized: "This Worker does not support that. It may need a newer version of NonGrata.")
        case .rateLimited:
            return String(localized: "Too many attempts. Wait a minute and try again.")
        case .server(let status, let message):
            if let message { return String(localized: "The Worker had a problem (\(status)): \(message)") }
            return String(localized: "The Worker had a problem (\(status)). Try again in a moment.")
        case .unexpectedStatus(let status, _):
            return String(localized: "Unexpected answer from the Worker (\(status)).")
        case .invalidResponse:
            return String(localized: "The Worker’s answer could not be understood.")
        case .transport(let detail):
            return String(localized: "Could not reach the Worker. \(detail)")
        }
    }

    static func message(for error: SigningKeyError) -> String {
        switch error {
        case .authenticationFailed:
            // Cancelled or failed, the request was never signed: say that nothing changed.
            return String(localized: "Not confirmed, so nothing was sent. Try again.")
        case .keyNotFound:
            return String(localized: "This device’s key for the Worker is missing. Remove the Worker and pair it again.")
        case .keyInvalidated:
            return String(localized: "This device’s key for the Worker no longer works because Face ID or Touch ID was set up again. Pair the Worker again.")
        case .unavailable:
            return String(localized: "This device has no Secure Enclave, so it cannot keep a pairing key.")
        case .system(let detail):
            return String(localized: "Key error: \(detail)")
        }
    }

    static func message(for error: PairingError) -> String {
        switch error {
        case .verificationCodeMismatch:
            return String(localized: "The Worker reported a different verification code than this device computed. Cancel this pairing in the terminal and start again.")
        case .rejected:
            return String(localized: "Pairing was rejected or expired. Run pnpm ng pair to start again.")
        case .expired:
            return String(localized: "The pairing expired before it was approved. Create a new one with pnpm ng pair.")
        }
    }

    static func message(for error: PairingLink.Failure) -> String {
        switch error {
        case .invalidWorkerURL:
            return String(localized: "This link does not point to a valid HTTPS Worker address.")
        case .unsupportedVersion:
            return String(localized: "This pairing link needs a newer version of the app.")
        case .invalidExpiry, .missingField("exp"):
            return String(localized: "This pairing link has no valid expiry. Create a new one with pnpm ng pair.")
        default:
            return String(localized: "This is not a valid NonGrata pairing link.")
        }
    }
}

// MARK: - Layout

private struct UsesSidebarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// `true` on iPad in a wide window and on the Mac, where Bans, Activity and Settings are in
    /// the sidebar instead of pushed on Home.
    var usesSidebar: Bool {
        get { self[UsesSidebarKey.self] }
        set { self[UsesSidebarKey.self] = newValue }
    }
}

extension View {
    /// Reloads a screen: by pulling down where there is a touch screen and, on the Mac, where
    /// that gesture does not exist, with a toolbar button. The Refresh command (Command-R) is
    /// the app's and reloads every open list (`AppModel.refresh`).
    func refreshes(_ action: @escaping @MainActor () async -> Void) -> some View {
        #if os(macOS)
        refreshable { await action() }
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await action() } }
                        .help("Refresh")
                }
            }
        #else
        refreshable { await action() }
        #endif
    }

    /// The keyboard goes away when the list is dragged and with a button above it, as well as
    /// when the field is submitted. `dismiss` clears the screen's focus.
    func hidesKeyboard(_ dismiss: @escaping () -> Void) -> some View {
        #if os(iOS)
        scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down", action: dismiss)
                }
            }
        #else
        self
        #endif
    }
}

// MARK: - Vocabulary

extension IdentifierKind {
    /// The name people see. The raw kind stays in parentheses only where it helps match logs.
    var title: LocalizedStringKey {
        switch self {
        case .idfv: "Vendor ID (IDFV)"
        case .install: "Install ID"
        case .icloud: "iCloud account"
        case .user: "User ID"
        case .androidID: "Android ID"
        }
    }

    /// `title` as a string, to go inside another sentence.
    var name: String {
        switch self {
        case .idfv: String(localized: "Vendor ID (IDFV)")
        case .install: String(localized: "Install ID")
        case .icloud: String(localized: "iCloud account")
        case .user: String(localized: "User ID")
        case .androidID: String(localized: "Android ID")
        }
    }

    /// What an identifier field asks for: the value itself, not the type.
    var placeholder: LocalizedStringKey {
        switch self {
        case .idfv: "Identifier for vendor (IDFV)"
        case .install: "Install ID"
        case .icloud: "iCloud record ID"
        case .user: "User ID"
        case .androidID: "Android ID"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .idfv: "Apple’s identifier for vendor: the same for all your apps on that device."
        case .install: "The ID NonGrata creates on first launch. It survives reinstalling the app."
        case .icloud: "The iCloud account’s record ID. A ban on it follows the person to their other devices."
        case .user: "An account ID from your own backend."
        case .androidID: "Android’s device ID (ANDROID_ID). It survives reinstalling the app."
        }
    }

    var symbol: String {
        switch self {
        case .idfv: "iphone"
        case .install: "app.badge"
        case .icloud: "icloud"
        case .user: "person"
        case .androidID: "candybarphone"
        }
    }
}

extension BanReason {
    var title: LocalizedStringKey {
        switch self {
        case .manual: "Manual"
        case .propagated: "Automatic"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .manual: "Added by an administrator."
        case .propagated: "Added by the Worker because a blocked device carried this identifier."
        }
    }
}

extension DeviceRole {
    var title: LocalizedStringKey {
        switch self {
        case .read: "Read only"
        case .admin: "Admin"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .read: "Can look, but not change anything."
        case .admin: "Can ban, unban and manage paired devices."
        }
    }
}

/// A type with its symbol, as the value of a row. Not a `Label`: as the content of a
/// `LabeledContent` a list lays a `Label` out like a row of its own, and the row grows several
/// times too tall.
struct KindValue: View {
    let kind: IdentifierKind

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: kind.symbol).accessibilityHidden(true)
            Text(kind.title)
        }
    }
}

extension DevicePlatform {
    var symbol: String {
        switch self {
        case .ios: "iphone"
        case .ipados: "ipad"
        case .macos: "laptopcomputer"
        case .other: "desktopcomputer"
        }
    }
}

/// What the app was doing when it checked, in plain words.
enum CheckIntent {
    static func title(_ raw: String?) -> Text? {
        guard let raw, !raw.isEmpty else { return nil }
        switch raw {
        case "launch": return Text("app launch")
        case "foreground": return Text("returning to the app")
        case "login": return Text("signing in")
        case "signup": return Text("signing up")
        // The app asked again on its own, without any of the above.
        case "refresh": return Text("checking again")
        default: return Text(verbatim: raw)
        }
    }
}

/// The platform of a check, as its usual name. `nil` for rows older than the Worker's migration
/// 0006, which did not record it.
enum CheckPlatform {
    static func title(_ raw: String?) -> Text? {
        guard let raw, !raw.isEmpty else { return nil }
        switch raw {
        case "ios": return Text(verbatim: "iOS")
        case "android": return Text(verbatim: "Android")
        default: return Text(verbatim: raw)
        }
    }
}

/// Who did something, from a log entry's `actor`.
enum ActorText {
    static func describe(_ entry: LogEntry, ownDeviceID: String?, name: (String?) -> String? = { _ in nil }) -> String? {
        guard let actor = entry.actor else { return nil }
        if actor == "token" { return String(localized: "From the terminal") }
        guard let id = entry.actorDeviceID else { return nil }
        if id == ownDeviceID { return String(localized: "From this device") }
        if let name = name(id) { return String(localized: "From \(name)") }
        return String(localized: "From another device")
    }
}

// MARK: - Shared views

/// A state in a few words, with its colour on the icon only: as the colour of the text, the
/// system's green, orange and red are too light to read on a white background.
struct StatusLabel: View {
    let title: Text
    let systemImage: String
    let color: Color

    var body: some View {
        Label {
            title
        } icon: {
            Image(systemName: systemImage).foregroundStyle(color)
        }
    }
}

/// A message with an optional retry button, for a failed load.
struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StatusLabel(title: Text(message), systemImage: "exclamationmark.triangle.fill", color: .red)
                .font(.callout)
            if let retry {
                Button("Try Again", action: retry)
                    .buttonStyle(.bordered)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Why Banned and Activity have nothing to list when the Worker's apps did not load: the error
/// with a way to try again, a Worker without apps, or the wait. Without it those screens would
/// wait forever, or call an empty answer "Nobody Is Banned".
struct AppsUnavailableView: View {
    let session: WorkerSession

    var body: some View {
        switch session.appsState {
        case .failed(let message):
            ContentUnavailableView {
                Label("Could Not Load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await session.loadApps(force: true) } }
            }
        case .loaded:
            ContentUnavailableView("No Apps", systemImage: "app.dashed",
                                   description: Text("This Worker has no app configured. Set HASH_PREFIX_<APP> and deploy it again."))
        case .idle, .loading:
            ProgressView()
        }
    }
}

/// Which of the Worker's apps the screens show. Only worth showing when it has more than one.
struct AppPicker: View {
    let session: WorkerSession

    var body: some View {
        Picker("App", selection: Binding(
            get: { session.currentApp?.name },
            set: { session.selectedApp = $0 }
        )) {
            ForEach(session.apps) { app in
                Text(verbatim: app.name).tag(Optional(app.name))
            }
        }
    }
}

/// For a device paired with read-only access, why a screen has no button to ban or unban. A
/// plain text: use it as a section's footer.
struct ReadOnlyNote: View {
    var body: some View {
        Text("This device has read-only access: it can look, but not ban or unban.")
    }
}

/// The footer of an infinite list: an error with retry, a spinner while there is more, or
/// nothing. The spinner asks for the next page whenever it is on screen, so a page that adds no
/// row (more checks of devices already listed, bans a search hides) does not stop the list.
struct PaginationFooter<Item: Sendable & Decodable & Identifiable>: View {
    let paginator: Paginator<Item>

    var body: some View {
        Group {
            if let error = paginator.lastError {
                ErrorBanner(message: ErrorText.message(for: error)) {
                    Task { await paginator.loadNext() }
                }
            } else if paginator.hasMore {
                HStack {
                    Spacer()
                    ProgressView()
                        .accessibilityLabel("Loading more")
                    Spacer()
                }
                // The first page is the screen's to ask for: it knows the filters.
                .task(id: paginator.pagesLoaded) {
                    if paginator.pagesLoaded > 0 { await paginator.loadNext() }
                }
            }
        }
        .listRowSeparator(.hidden)
    }
}

/// A hash, a ref or another identifier, monospaced, middle-truncated and selectable.
struct CodeText: View {
    let text: String
    var font: Font = .system(.footnote, design: .monospaced)

    var body: some View {
        Text(text)
            .font(font)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
    }
}

/// A support code, the way the suspended screen shows it. Always on one line: wrapped, the
/// system hyphenates it, and it reads as another code.
struct SupportCodeText: View {
    let ref: String
    var font: Font = .system(.body, design: .monospaced).weight(.medium)

    var body: some View {
        Text(ref)
            .font(font)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityLabel(Text("Support code \(ref.map(String.init).joined(separator: " "))"))
    }
}

/// A small capsule label. The colour is the background's: the text stays readable.
struct Badge: View {
    let text: LocalizedStringKey
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(.primary)
            .background(color.opacity(0.22), in: Capsule())
    }
}

/// A date shown relative to now ("3 hours ago"), with the exact time for VoiceOver.
struct WhenText: View {
    let date: Date

    var body: some View {
        Text(date, format: .relative(presentation: .named))
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityLabel(Text(date, format: .dateTime))
    }
}

/// The layout of a list row that has a date: an icon, the content and, at the trailing edge,
/// when it happened (with `extra` under it). At the accessibility text sizes a column for the
/// date leaves the content a few characters per line, so the date goes under the content.
struct DatedRow<Icon: View, Content: View, Extra: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let date: Date
    @ViewBuilder let icon: () -> Icon
    @ViewBuilder let content: () -> Content
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            icon()
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    content()
                    WhenText(date: date)
                    extra()
                }
            } else {
                // Not a spacer after it: the stack would split the width between the two, and
                // a note would wrap at half the row.
                VStack(alignment: .leading, spacing: 3) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 3) {
                    WhenText(date: date)
                    extra()
                }
            }
        }
    }
}

extension DatedRow where Extra == EmptyView {
    init(date: Date, @ViewBuilder icon: @escaping () -> Icon, @ViewBuilder content: @escaping () -> Content) {
        self.init(date: date, icon: icon, content: content, extra: { EmptyView() })
    }
}

/// One check, in plain words: Blocked or Allowed, what the app was doing, and when. With
/// `showsRef`, the device's support code too.
struct CheckRow: View {
    let check: Check
    var showsRef = true

    var body: some View {
        DatedRow(date: check.createdAt) {
            Image(systemName: check.blocked ? "nosign" : "checkmark.circle")
                .foregroundStyle(check.blocked ? .red : .green)
                .accessibilityHidden(true)
        } content: {
            headline
            if showsRef, let ref = check.ref {
                SupportCodeText(ref: ref, font: .system(.subheadline, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Blocked · app launch · Android", as one text so it wraps naturally in any language.
    private var headline: Text {
        let verdict = Text(check.blocked ? "Blocked" : "Allowed").fontWeight(.medium)
        return [CheckIntent.title(check.intent), CheckPlatform.title(check.platform)]
            .compactMap { $0 }
            .reduce(verdict) { $0 + Text(verbatim: " · ").foregroundStyle(.secondary) + $1.foregroundStyle(.secondary) }
    }

    /// Why a check was blocked: the list, Apple's flag, or both.
    static func reason(_ check: Check) -> Text? {
        guard check.blocked else { return nil }
        switch (check.matched, check.bit0 == true) {
        case (true, true): return Text("On the ban list and flagged at Apple")
        case (true, false): return Text("On the ban list")
        case (false, true): return Text("Flagged at Apple (DeviceCheck)")
        case (false, false): return nil
        }
    }
}

/// One blocked device in a list: its support code, what its app was doing the last time, when,
/// and how many of the listed checks are its.
struct BlockedDeviceRow: View {
    let device: DeviceActivity

    var body: some View {
        DatedRow(date: device.latest.createdAt) {
            Image(systemName: "nosign")
                .foregroundStyle(.red)
                .accessibilityHidden(true)
        } content: {
            if let ref = device.latest.ref {
                SupportCodeText(ref: ref)
            } else {
                Text("Blocked").fontWeight(.medium)
            }
            if let detail = Self.detail(device.latest) {
                detail.font(.caption).foregroundStyle(.secondary)
            }
        } extra: {
            if device.count > 1 {
                Text("Blocked \(device.count) times").font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "app launch · Android", or whichever of the two the check has.
    private static func detail(_ check: Check) -> Text? {
        let parts = [CheckIntent.title(check.intent), CheckPlatform.title(check.platform)].compactMap { $0 }
        guard let first = parts.first else { return nil }
        return parts.dropFirst().reduce(first) { $0 + Text(verbatim: " · ") + $1 }
    }
}

/// One of an account's devices: its support code, how its last check went, and when the account
/// was last seen on it.
struct LinkedDeviceRow: View {
    let device: LinkedDevice
    /// Blocking is off: a blocked check was let in.
    var isObserving = false

    var body: some View {
        DatedRow(date: device.lastSeen) {
            Image(systemName: device.blocked.map { $0 ? "nosign" : "checkmark.circle" } ?? "questionmark.circle")
                .foregroundStyle(device.blocked.map { $0 ? Color.red : Color.green } ?? Color.secondary)
                .accessibilityHidden(true)
        } content: {
            SupportCodeText(ref: device.ref)
            lastCheck.font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var lastCheck: Text {
        switch device.blocked {
        case true? where isObserving: Text("Would have been blocked on its last check")
        case true?: Text("Blocked on its last check")
        case false?: Text("Allowed on its last check")
        case nil: Text("No checks in the last 30 days")
        }
    }
}

/// One of the accounts used on a device. The Worker keeps only its hash, so that is its name.
struct LinkedUserRow: View {
    let user: LinkedUser

    var body: some View {
        DatedRow(date: user.lastSeen) {
            Image(systemName: user.banned ? "person.crop.circle.badge.xmark" : "person.crop.circle")
                .foregroundStyle(user.banned ? Color.red : Color.secondary)
                .accessibilityHidden(true)
        } content: {
            // For the eye only: the whole hash is in the row's menu, Copy Hash.
            Text(verbatim: "\(user.hash.prefix(12))…")
                .font(.system(.body, design: .monospaced).weight(.medium))
                .lineLimit(1)
                .accessibilityHidden(true)
            Text(user.banned ? "Banned account" : "Account not banned")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The arrow at the end of a search field that runs it. Its target is 44 points, as touch needs,
/// while its layout keeps the glyph's size, so the row does not grow.
struct GoButton: View {
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.right.circle.fill")
                .font(.title2)
                // A target beyond the glyph's bounds: the row lays out the glyph alone.
                .background {
                    Color.clear
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

extension View {
    /// A chevron after a row that opens something. A Mac list draws none for a navigation link,
    /// so nothing said the row could be clicked; iOS draws its own.
    func opensDetail() -> some View {
        #if os(macOS)
        HStack {
            self
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        #else
        self
        #endif
    }

    /// A section footer of a `List` (not a `Form`): the Mac draws it in bold, like a header.
    func listFooter() -> some View {
        #if os(macOS)
        font(.footnote).fontWeight(.regular)
        #else
        self
        #endif
    }
}

/// A step of the pairing flow: "Step 2 of 3" and what to do.
struct StepHeader: View {
    let step: Int
    let total: Int
    let title: LocalizedStringKey
    var centered = false

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 4) {
            Text("Step \(step) of \(total)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
                .textCase(.uppercase)
            Text(title)
                .font(.title3.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A full-width prominent button inside a grouped list, without the row chrome.
struct ProminentRowButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            label()
                .labelStyle(RowButtonLabelStyle())
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

/// Icon and title side by side, centred as one. A list's own label style gives the icon a
/// leading column (the title ends up off centre) and tints it with the accent colour, which on
/// a prominent button is the colour of the background.
private struct RowButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon
            configuration.title
        }
    }
}

/// Copies to the clipboard on every platform.
enum Clipboard {
    static func copy(_ string: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #else
        UIPasteboard.general.string = string
        #endif
    }
}
