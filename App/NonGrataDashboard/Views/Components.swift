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

/// The footer of an infinite list: a spinner, an error with retry, or "end of list".
struct PaginationFooter<Item: Sendable & Decodable & Identifiable>: View {
    let paginator: Paginator<Item>

    var body: some View {
        Group {
            if paginator.isLoading {
                HStack {
                    Spacer()
                    ProgressView()
                        .accessibilityLabel("Loading more")
                    Spacer()
                }
            } else if let error = paginator.lastError {
                ErrorBanner(message: ErrorText.message(for: error)) {
                    Task { await paginator.loadNext() }
                }
            } else if !paginator.hasMore, !paginator.items.isEmpty {
                Text("End of list")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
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

extension IdentifierKind {
    var title: LocalizedStringKey {
        switch self {
        case .idfv: "Vendor ID (idfv)"
        case .install: "Install ID"
        case .icloud: "iCloud account"
        case .user: "User ID"
        case .androidID: "Android ID"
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
        case .propagated: "Propagated"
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
