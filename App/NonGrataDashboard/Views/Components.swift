// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// User-facing text for every error the kit can throw. The Worker's own `error` strings are
/// shown as they come: they are short English sentences meant for that.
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
            return String(localized: "That is a hash, not the identifier. Turn on “I have the hash”.")
        case .badRequest(let reason):
            return reason
        case .invalidPairing:
            return String(localized: "This pairing link is no longer valid: it expired, was already used, or was cancelled. Create a new one with pnpm ng pair.")
        case .unauthorized:
            return String(localized: "The Worker did not accept this device. It may have been revoked, or the pairing was not approved.")
        case .clockSkew(let serverTime):
            let minutes = max(1, Int((abs(serverTime.timeIntervalSinceNow) / 60).rounded()))
            return String(localized: "This device’s clock is \(minutes) minutes away from the Worker’s. Turn on Set Automatically in the date and time settings, then try again.")
        case .forbidden:
            return String(localized: "This device’s role does not allow that.")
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
            return String(localized: "Authentication was cancelled or failed.")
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
        case .idfv: "Device (idfv)"
        case .install: "Install"
        case .icloud: "iCloud account"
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
        case .androidID: "The Android device ID, for a future Android SDK."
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

/// A message with an optional retry button, for a failed load.
struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.callout)
            if let retry {
                Button("Try Again", action: retry)
                    .buttonStyle(.bordered)
            }
        }
        .accessibilityElement(children: .combine)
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

/// A support code, the way the suspended screen shows it.
struct SupportCodeText: View {
    let ref: String
    var font: Font = .system(.body, design: .monospaced).weight(.medium)

    var body: some View {
        Text(ref)
            .font(font)
            .accessibilityLabel(Text("Support code \(ref.map(String.init).joined(separator: " "))"))
    }
}

/// A small capsule label.
struct Badge: View {
    let text: LocalizedStringKey
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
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

/// One check, in plain words: Blocked or Allowed, what the app was doing, and when. With
/// `showsRef`, the device's support code too.
struct CheckRow: View {
    let check: Check
    var showsRef = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: check.blocked ? "nosign" : "checkmark.circle")
                .foregroundStyle(check.blocked ? .red : .green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                headline
                if showsRef, let ref = check.ref {
                    SupportCodeText(ref: ref, font: .system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            WhenText(date: check.createdAt)
        }
        .accessibilityElement(children: .combine)
    }

    /// "Blocked · app launch", as one text so it wraps naturally in any language.
    private var headline: Text {
        let verdict = Text(check.blocked ? "Blocked" : "Allowed").fontWeight(.medium)
        guard let intent = CheckIntent.title(check.intent) else { return verdict }
        return verdict + Text(verbatim: " · ").foregroundStyle(.secondary) + intent.foregroundStyle(.secondary)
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
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "nosign")
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                if let ref = device.latest.ref {
                    SupportCodeText(ref: ref)
                } else {
                    Text("Blocked").fontWeight(.medium)
                }
                if let intent = CheckIntent.title(device.latest.intent) {
                    intent.font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                WhenText(date: device.latest.createdAt)
                if device.count > 1 {
                    Text("\(device.count) checks").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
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
            label().frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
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
