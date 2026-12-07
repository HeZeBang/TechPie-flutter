# Xiaomi Band 9

Vela companion for `club.geekpie.techpie`. This first upstream version contains
the schedule and a **read-only** assignment list, using the gray/black Band 9 UI.
The phone integration remains in PR #195; its Android bridge lives beside
`WearEngineBridge.kt` in `android/app/src/main/kotlin/club/geekpie/techpie/wear/`.

## Scope and source

The UI and logo derive from `steven42121/techpie_wear` tag `v1.0.3`, commit
`f138b7023753d6d0a1ab2d0ae0443274cadc5fce` (`vela/band`). Payment screens,
QR/signing libraries, offline credentials, Pro/circular layouts, reminders and
schema-v2 work are excluded. The independent full-feature wrist project is not
replaced by this directory. The application script adds bounded validation,
consent, lifecycle cancellation and cached snapshots; this is a new build of
the reduced source, not the original published binary.

SDK previews (disconnected/empty state, throwaway signed build):
[privacy](docs/preview/privacy.png), [schedule](docs/preview/schedule.png),
[assignments](docs/preview/assignments.png). Capture hashes and limitations are
recorded in [provenance.json](docs/preview/provenance.json).

## Build and checks

Requires Node 22, npm, and the SDK versions in `package-lock.json`.

```sh
cd xiaomi_watch
npm ci --no-audit --no-fund
npm test
npm run build
npm run test:bundle
npm start
```

`pubspec.yaml` is the **only application version source**. The prebuild step
generates ignored `src/manifest.json`; release candidates retain the product
`X.Y.Z` platform stamp and global `+B` build number. `package.json`'s version
is tooling metadata. Do not hand-edit a generated manifest or introduce a
separate wrist release counter.

The PR check runs source and actual compiled-page regressions in three host
timezones. `npm run test:signing` requires Java/keytool and OpenSSL 3. It creates
a throwaway JKS with distinct store/key passwords, builds a production-mode RPK,
verifies both signature envelopes and file digests, rejects tampering and a wrong
certificate, and checks cleanup after success/failure. That RPK is a **test
artifact**, not a production download. `npm run test:release-bundle` runs the
page tests against the resulting production-mode JavaScript.

## Production signing and GitHub Release

`.github/workflows/android-release.yml` builds the wrist RPK in the **existing
Android signing job**, under its `android-release` environment, after verifying
the Android APKs. It uses the same `ANDROID_KEYSTORE_PATH`, alias, store password
and key password. No new production secrets are needed. Existing repository
environment protection rules still determine whether that job needs approval;
this change does not configure GitHub environment rules.

`scripts/sign-release.mjs` exports only that alias into a temporary PKCS12,
checks the pinned official DER SHA-256 fingerprint and RSA key/certificate pair,
then calls `aiot release`. It refuses an existing local `sign/` directory and
never falls back to a bundled debug key. Temporary plaintext keys and exported
keystore are removed in `finally`, and are never uploaded as artifacts. The
output must match the generated package/version and certificate.

The official certificate fingerprint pinned by the Android workflow is:

```text
1c8155ee7940f2bef76816f24fce3044a7a083ed2032bb9dcef3de7be4284a98
```

The asset name is `TechPie-<release-name>-xiaomi-band9.rpk`. It attaches to the
same draft as the APKs; the existing release orchestrator waits for the Android
job and includes the RPK in its final checksum list. Use the normal release
process; do not create manual tags or overwrite an already published release
with a locally signed binary. No production keystore is included here.

To independently verify a downloaded RPK against an independently trusted
Android signing certificate in PEM/DER form:

```sh
node scripts/verify_rpk.cjs /path/to/TechPie-release-xiaomi-band9.rpk /path/to/trusted-android-certificate.pem
```

Previously distributed standalone test RPKs use a different signing identity
and independent build numbers. This is not a verified in-place upgrade from
those packages; do not bypass downgrade/certificate checks or clear user data
as part of release verification.

## Phone protocol and lifecycle

The v1 wire contract is unchanged:

| Direction | Message |
| --- | --- |
| wrist → phone | `schedule.req`, `date: YYYY-MM-DD`, `week: true/false` |
| phone → wrist | `schedule.snap` with `date/courses`, or `schedule.week` with `days` |
| wrist → phone | `assignments.req` |
| phone → wrist | `assignments.snap` with `items` |
| either | `ping` / `pong` |

Course fields are `n/loc/s/e/st`; assignment fields are
`title/course/kind/due/left`. Only these fields are cached. A snapshot may use
`<type>.chunk` with `seq/total/data`. The first part is `seq=0`; up to 64 parts,
8192 characters per part and 131072 buffered characters in total are accepted.
An incomplete transfer expires on the next fragment after ten seconds and is
cleared on disconnect/hide/destroy. Nested chunks or a reassembled different
message type are rejected. The phone's existing 2400-character segmentation
and 8-second native/12-second Dart request bounds are unchanged.
The phone's week response covers today −7 through +6; navigation beyond that
window uses its existing single-day endpoint (`week: false`). A fresh cache
does not suppress a request for a date missing from that cache.

The watch accepts up to 31 days, 64 courses per day, ten assignment items and
512 characters per text field, subject to the aggregate size bound. It formats
only the visible day's courses and retains one presentation cache. Scheduling
uses Shanghai campus dates even when the host timezone differs. Week data is
cached for seven days and assignments for one day. A missing storage callback
has a two-second bound; late cached data cannot overwrite a live snapshot.

The first local privacy confirmation must be durably saved before application
business reads/sends. Native feature initialization is separately controlled by
the Vela runtime. Connection and sync run on separate deferred turns after
page readiness; hidden pages pause queued work, and destruction releases page
references and timers. No background reminder or payment implementation is
implied by a connection or pong.

## Acceptance limits

Keep the phone's Xiaomi device detail page and wrist app open to sync; then
disconnect to view cached data. Assignment actions are intentionally absent.
The v1 protocol does not supply account scope/revision fields: this first
integration does **not** claim account-isolated wrist caches, and cached data
can remain after phone logout. A later protocol change must address that
explicitly instead of inventing a wrist-provided identity.

Host tests and SDK previews are not proof of production XMS registration, real
Bluetooth delivery, physical-device memory/CPU performance, or install/upgrade
success. Those remain device acceptance steps with a formally signed package.
