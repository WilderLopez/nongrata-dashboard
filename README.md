<p align="center">
  <img src="App/NonGrataDashboard/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-mac-128@2x.png" width="128" height="128" alt="NonGrata Dashboard icon">
</p>

# NonGrata Dashboard

A native app for iPhone, iPad and Mac to administer your own
[NonGrata](https://github.com/WilderLopez/nongrata) Worker. Built around what you open it for: a
user wrote to support with the code on their "access suspended" screen and you want to see that
device and unban it; you want to ban someone; or you want a glance at whether blocking is on and
what was blocked lately.

It talks only to your Worker. There is no account, no server of ours and no analytics.

> **Status: first version.** Pairing follows NonGrata's
> [DEVICE-PAIRING.md](https://github.com/WilderLopez/nongrata/blob/main/docs/DEVICE-PAIRING.md).
> It needs a Worker version that supports pairing, which is **not released yet**. Until then you
> can try every screen with the sample data, and debug builds can connect with the Worker's admin
> token.

## Screenshots

*Coming soon.*

## How it works

- **Pairing, once per Worker.** On your computer, `pnpm ng pair` shows a QR code. The app scans
  it (or you paste the link on a Mac), shows you the Worker's address so a link that points
  elsewhere is noticed, and creates a P-256 key in the device's **Secure Enclave**. Both the app
  and the terminal then show the same 6-digit code, with the time left; you approve it in the
  terminal. If you answer no there, or the 10 minutes run out, the app deletes the key.
- **Every request is signed** with that key. The private key never leaves the Secure Enclave,
  and the app asks for Face ID or Touch ID: once per session for reading, and again before every
  ban, unban or revoke.
- **Roles.** A device paired as `read` can look but not change anything; an `admin` device can
  also ban, unban and revoke other devices. Any device can revoke itself: "Remove This Worker"
  does that and then deletes its key.
- **Re-enrolling Face ID or Touch ID** invalidates the key (it is tied to the enrollment). The
  app notices, marks the Worker "Needs pairing again" and explains what to do.
- **Only hashes.** The Worker never stores raw identifiers, so neither does the app: a value you
  type to ban or look up is hashed by the Worker and not kept.

## Features

- **Home**: one field that finds a device by its support code or its install ID, whether blocking
  is on, and the devices blocked lately. One Worker and one app need no choosing; with several,
  the app name in the title is a menu and Settings lists the Workers.
- **Device**: blocked, allowed, banned or unban pending, its last checks, and one button: unban
  the whole device, or ban it when it was found by its install ID.
- **Banned**: one row per device, by its support code, whatever the number of identifiers it is
  banned by; a ban the Worker cannot tie to a device (an account, say) has a row of its own. Plain
  names for the kinds ("Vendor ID (IDFV)", "Install ID", "iCloud account", "User ID"), "Automatic" for
  bans the Worker spread, search, filters and swipe to unban: a device's row unbans the whole
  device. Devices unbanned by support code show on top until their next check: their automatic
  bans leave the list with the unban, and they get back in on that check.
- **Look up an identifier**: a value from your backend or logs, or its hash; then ban or unban it.
- **Activity**: blocked devices, all checks, and the changes administrators made.
- **Settings**: the Worker and its apps, this device's access, the paired devices (with revoke and
  the history of pairings), the Workers on this device, and removing the Worker.
- On iPhone, one navigation stack. On iPad and Mac, a short sidebar (Home, Banned, Activity,
  Settings).
- **Sample data**, from the first screen ("Explore Sample Data"). Nothing is sent.
- English and Spanish, Dynamic Type, VoiceOver labels, dark mode. Apple frameworks only, no
  third-party dependencies.

## Requirements

- Xcode with Swift 6 (Xcode 16 or later) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).
- iOS 17, iPadOS 17 or macOS 14. On a Mac, Apple silicon or a T2 chip (for the Secure Enclave).
- A NonGrata Worker that supports pairing (not released yet), or the sample data.

## Build

```sh
cp App/Config/Local.example.xcconfig App/Config/Local.xcconfig   # git ignores it
# Fill in your Team ID and a bundle ID your team can register.
make generate                     # creates App/NonGrataDashboard.xcodeproj with XcodeGen
open App/NonGrataDashboard.xcodeproj
```

Without `Local.xcconfig` the project still builds, unsigned. A signed build is needed to use the
Keychain and the Secure Enclave; the iOS Simulator has no Secure Enclave, so debug builds there
keep the key in software (clearly marked, never in a release build).

```sh
make test     # the logic package's tests (swift test)
make build    # XcodeGen, then xcodebuild for the iOS Simulator and for macOS
make check    # no private terms, vectors in sync, tests, build
```

`make check` also runs `scripts/check-public.sh`, which fails if a file git would commit contains
any term listed in a local, git-ignored `.public-terms` file (one per line). Use it to keep your
Team ID, bundle ID or Worker address out of the repo.

### Trying it before pairing is released

- **Sample data**: "Explore Sample Data" on the first screen.
- **Debug builds only**: Connect a Worker → "Connect With Admin Token". The token can do
  everything in that Worker, so this screen does not exist in release builds. Older Workers cannot
  list their apps, so you type the app names too.

## Layout

| Path | What it is |
|---|---|
| `Packages/NonGrataAdminKit` | All the logic, as a Swift package with tests: models, `AdminClient`, keyset pagination, request signing, pairing, the Secure Enclave key store, Keychain storage and the demo Worker. |
| `App/` | The SwiftUI app (`project.yml` for XcodeGen, `Config/` for signing values). |
| `App/Icon/AppIcon.svg` | The icon source; `make icon` renders the PNGs. |
| `scripts/` | `check-public.sh`, `check-vectors.sh` and `render-icon.sh`. |

The signature tests read NonGrata's own `spec/device-signature-vectors.json`, the file the
Worker's tests read too, copied into the package as a test resource. `make vectors` (part of
`make check`) fails if that copy differs from a NonGrata checkout next to this repo (or at
`$NONGRATA_DIR`); `make sync-vectors` copies it over. `GoldenVectorTests.swift` adds more vectors
computed with `shasum` and `openssl`.

## License

[MIT](LICENSE).
