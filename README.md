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
> [DEVICE-PAIRING.md](https://github.com/WilderLopez/nongrata/blob/main/docs/DEVICE-PAIRING.md)
> and needs a Worker deployed from NonGrata's current `main`. Without a Worker, every screen can
> be tried with the sample data.

## Screenshots

*Coming soon.*

## Set up from scratch

Three steps: a Worker, the app, and pairing the two. NonGrata's
[Dashboard setup guide](https://github.com/WilderLopez/nongrata/blob/main/docs/DASHBOARD-SETUP.md)
([en español](https://github.com/WilderLopez/nongrata/blob/main/docs/es/CONFIGURAR-DASHBOARD.md))
has every command of steps 1 and 3, and what to do when one fails.

### 1. Deploy a Worker

Follow [step 1 of the guide](https://github.com/WilderLopez/nongrata/blob/main/docs/DASHBOARD-SETUP.md#1-deploy-the-worker):
it creates the database, sets the secrets and deploys. Keep the `ADMIN_TOKEN` you choose there:
step 3 needs it.

Your app already has a NonGrata Worker? One deployed before pairing existed needs the newer
migrations and a new deploy
([1.4](https://github.com/WilderLopez/nongrata/blob/main/docs/DASHBOARD-SETUP.md#14-a-worker-deployed-before-pairing-existed));
any other is ready.

### 2. Build the app

You need Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`). From a checkout of this repo:

```sh
cp App/Config/Local.example.xcconfig App/Config/Local.xcconfig   # git ignores it
# In Local.xcconfig: your Team ID and a bundle ID your team can register.
make generate                     # creates App/NonGrataDashboard.xcodeproj with XcodeGen
open App/NonGrataDashboard.xcodeproj
```

In Xcode, choose your Mac or your iPhone and run.

### 3. Pair the app with the Worker

In your NonGrata checkout, with the Worker's address and the `ADMIN_TOKEN` of step 1:

```sh
export NONGRATA_URL=https://nongrata-<your-app>.<your-subdomain>.workers.dev
export NONGRATA_ADMIN_TOKEN=<your ADMIN_TOKEN>
pnpm ng pair app=<your-app> role=admin label="My Mac"
```

The terminal shows a QR code and a link, and waits. In the app, choose **Connect Your Worker**:

- **iPhone or iPad**: Scan QR Code.
- **Mac**: copy the link the terminal prints (`nongrata://pair?…`) and paste it. Opening the link
  does the same.

The app shows the Worker's address. Check that it is yours and choose **Pair This Device**. The
app and the terminal now show a 6-digit code: if both are the same, answer `y` in the terminal,
and the app opens on your Worker.

The link works once, for 10 minutes. Run the command again for each device; `role=read` pairs one
that can look but not change anything.

More in the guide's [step 3](https://github.com/WilderLopez/nongrata/blob/main/docs/DASHBOARD-SETUP.md#3-pair-the-app-with-the-worker):
checking the pairing from the terminal, revoking a device, and
[what to do if something goes wrong](https://github.com/WilderLopez/nongrata/blob/main/docs/DASHBOARD-SETUP.md#if-something-goes-wrong).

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

- **Home**: one field that finds a device by its support code or its install ID (and an account by
  its user ID, see Accounts below), whether blocking is on, and the devices blocked lately. One Worker and one app need no choosing; with several,
  the app name in the title is a menu and Settings lists the Workers.
- **Device**: blocked, allowed, banned or unban pending, its checks of the last 30 days (each with
  what the app was doing and whether it is iOS or Android), and one button: unban the whole device, or ban it when it was found by its install ID.
- **Banned**: one row per device, by its support code, whatever the number of identifiers it is
  banned by; a ban the Worker cannot tie to a device (an account, say) has a row of its own. Plain
  names for the kinds ("Vendor ID (IDFV)", "Install ID", "iCloud account", "User ID", "Android ID"), "Automatic"
  for bans the Worker spread, search, filters and swipe to unban: a device's row unbans the whole
  device. Devices unbanned by support code show on top until their next check: their automatic
  bans leave the list with the unban, and they get back in on that check. A ban waits for the
  device's next check too: until the Worker has blocked it, its row says "Ban pending", and its
  details say when it was blocked.
- **Look up an identifier**: a value from your backend or logs, or its hash; then ban or unban it.
- **Accounts**, for an app whose Worker links users to devices (`LINK_USERS_<APP>`): a user ID
  shows whether the account is banned and the devices it was used on, each one a tap from its
  screen; a device lists the accounts used on it, as hashes, so the account behind a support code
  can be banned too. Capital letters in a user ID do not matter (a Worker from before NonGrata
  lowercased them takes it as typed).
- **Activity**: the devices blocked lately and the changes administrators made.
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
- A NonGrata Worker deployed from NonGrata's current `main` (it has pairing), or the sample data.

## Development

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

### Archiving for App Store Connect

`make archive` (or `archive-ios`, `archive-macos`) builds signed Release archives and exports an
`.ipa` and a `.pkg` under `build/Export`, with the options in `App/Config/ExportOptions.plist`.
It uploads nothing. The version is `MARKETING_VERSION` in `App/project.yml`; `make archive
BUILD=2` sets the build number.

### Xcode Cloud

The repo is ready for [Xcode Cloud](https://developer.apple.com/xcode-cloud/), which archives in
Apple's cloud and sends the builds to App Store Connect. The Xcode project is not in the repo, so
`App/ci_scripts/ci_post_clone.sh` makes it on each build: it installs XcodeGen, writes
`Config/Local.xcconfig` with the Team ID and bundle ID that Xcode Cloud provides for your app, and
generates the project. To set it up, once:

1. Push the repo to GitHub, GitLab or Bitbucket, and run `make generate` with your
   `Local.xcconfig` in place.
2. Open `App/NonGrataDashboard.xcodeproj` in Xcode. In the Report navigator choose Cloud, then
   Get Started, pick the NonGrataDashboard product and grant access to the repository.
3. In the workflow, add an Archive action for iOS and another for macOS, and, to run the
   package's tests there too, a Test action on macOS with the NonGrataDashboard scheme.
4. If you have uploaded builds by hand, set the next build number in App Store Connect (your app,
   Xcode Cloud, Settings, Build Number) above the last one: Xcode Cloud numbers its own builds.

### Trying it without pairing

- **Sample data**: "Explore Sample Data" on the first screen.
- **Debug builds only**: Connect a Worker → "Connect With Admin Token". The token can do
  everything in that Worker, so this screen does not exist in release builds. Older Workers cannot
  list their apps, so you type the app names too.

## Layout

| Path | What it is |
|---|---|
| `Packages/NonGrataAdminKit` | All the logic, as a Swift package with tests: models, `AdminClient`, keyset pagination, request signing, pairing, the Secure Enclave key store, Keychain storage and the demo Worker. |
| `App/` | The SwiftUI app (`project.yml` for XcodeGen, `Config/` for signing values, `ci_scripts/` for Xcode Cloud). |
| `App/Icon/AppIcon.svg` | The icon source; `make icon` renders the PNGs. |
| `scripts/` | `check-public.sh`, `check-vectors.sh` and `render-icon.sh`. |
| `metadata/` | The App Store listing, in English and Spanish, in the layout `asc metadata` reads. |
| `PRIVACY.md` | The privacy policy: the app collects nothing. |

The signature tests read NonGrata's own `spec/device-signature-vectors.json`, the file the
Worker's tests read too, copied into the package as a test resource. `make vectors` (part of
`make check`) fails if that copy differs from a NonGrata checkout next to this repo (or at
`$NONGRATA_DIR`); `make sync-vectors` copies it over. `GoldenVectorTests.swift` adds more vectors
computed with `shasum` and `openssl`.

## License

[MIT](LICENSE).
