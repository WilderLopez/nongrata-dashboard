# Privacy Policy

*NonGrata Dashboard. Last updated: November 20, 2026.*

NonGrata Dashboard collects no data. There is no account, no server of ours, no analytics, no
advertising and no tracking.

## What the app talks to

Only the NonGrata Workers you pair it with. A Worker is a server you (or your organization)
deploy and control; what it stores and for how long is described in
[NonGrata's documentation](https://github.com/WilderLopez/nongrata). The app sends your requests
to that Worker and shows what it answers. Nothing is sent to the developer of this app or to
anyone else.

## What stays on your device

- For each paired Worker: its address, the names of its apps, and this device's ID and role in
  it, in the Keychain.
- The key that signs your requests, in the Secure Enclave. It cannot leave the device.
- Which Worker and which of its apps you had open last, so the app opens on them.

"Remove This Worker" in Settings deletes all of it for that Worker.

## Permissions

- **Camera**: only to scan the pairing QR code. Images are not stored or sent.
- **Face ID or Touch ID**: to use the signing key. The app never sees your biometric data.

## Sample data

"Explore Sample Data" runs entirely on the device, with made-up data. Nothing is sent.

## Contact

Questions about this policy: open an issue in the
[app's repository](https://github.com/WilderLopez/nongrata-dashboard/issues).
