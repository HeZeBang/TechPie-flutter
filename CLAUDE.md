# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Working agreements

`AGENTS.md` is a pointer to this file (`@CLAUDE.md`), so these rules bind every
agent working here, not only Claude Code.

- **Read [docs/product-language.md](docs/product-language.md) and [DESIGN.md](DESIGN.md) at the start of every
  session** and follow them in all tasks and in every reply: `product-language.md`
  fixes the product wording (for example "Deadline", never the retired phrasing it
  lists), and `DESIGN.md` defines the mandatory PieUI component, 1:1 skeleton,
  motion, and cross-platform visual engineering rules.

## Project Overview

TechPie is a Flutter app providing third-party campus services for ShanghaiTech University. It supports Android, iOS, Linux, macOS, and HarmonyOS NEXT (OHOS). The backend API lives at `techpie.geekpie.club/api` (prod) / `localhost:3000` (dev toggle in settings).

## Cross-platform parity

TechPie ships one product on Android, iOS, Linux, macOS, Windows and HarmonyOS
NEXT (OHOS). **Every platform is a target, not a fallback.** Two differences are
declared up front: web is not a product target — the `kIsWeb` guards exist so
shared code compiles, never to define what a platform can do — and the watch
companion may differ where its surface genuinely forces it. Everything else gets
the same feature with the same behaviour.

1. **Never drop a feature from a platform to make a build compile or a page look
   right.** A platform that lacks an API is a problem to solve — adaptive layout,
   a capability probe with a fallback, a plugin fork (as with
   `flutter_secure_storage_ohos`), or a native channel — not a reason to hide an
   entry point, return early, or render nothing. "This platform is not adapted
   yet" is not a merge reason; adapt it.
2. **A platform branch must buy a unified experience, not an exemption.** Branch
   to keep behaviour equal (native chrome, system pickers, haptics, gestures),
   never to make one platform quietly do less.
3. **Prefer the neutral route, in this order**: an existing cross-platform
   dependency → an implementation already in this repository
   (`lib/widgets/adaptive_*`, `lib/utils/adaptive_layout.dart`,
   `lib/features/campus_card/platform/`) → a named capability helper → a platform
   branch, last. Search before you branch: `rg 'isIos\(\)|isOhos\(\)|isDesktop\(\)' lib`
   shows how the same question is answered elsewhere; do not invent a third
   answer.
4. **Keep the check central.** Platform predicates live in
   `lib/utils/platform.dart` (`isIos()`, `isOhos()`, `isAndroid()`, `isMacOs()`,
   `isLinux()`, `isDesktop()`, `isApplePlatform()`). Outside that file, never spell
   `defaultTargetPlatform`, `TargetPlatform.x`, `Platform.isX`, the `'ohos'`
   string, or `Theme.of(context).platform` to decide behaviour: add a named
   capability helper (`supportsX()` / `usesX()`) there, so one question has one
   answer. A `Theme.of(context).platform` branch in a page is the same special
   case as an `isIos()` one. The raw checks already in the tree are known debt:
   do not copy one into new code and do not extend one — route the question
   through a helper instead.
5. **Declare every special case in the PR, prominently.** A PR that adds or widens
   a platform branch must carry a **Platform special cases** section at the top of
   its description: a table of `file:line`, the class (see below), the platform,
   what the branch does, what every other platform does instead, and how it will be
   removed (or why it is permanent). An undeclared branch is a review blocker
   however small the diff is, and reviewers treat a silent platform exclusion as a
   bug.
6. **Cover the branch.** Widget tests reach platform branches through the
   `@visibleForTesting` switches in `platform.dart` (`debugUsesIosLiquidGlass`,
   `debugForceDirectIosUiKitViews`, `debugForceMacosNativeUiModals`); a new branch
   none of them can exercise is untested, not unreachable.

### Telling an idiom from an exclusion

Classify every branch before writing it; reviewers use the same three classes:

| Class | What it does | Verdict |
| --- | --- | --- |
| **Idiom** | Keeps the same screens, actions and data, and draws them the way the platform draws them: iOS 26 Liquid Glass chrome (`usesIosLiquidGlass()`, a version probe whose `usesLegacyIosChrome()` is a complete fallback), Cupertino vs Material pickers, macOS menus, system haptics | expected; deleting it would only make the platform look foreign |
| **Capability fallback** | The platform genuinely lacks an API, so the feature arrives another way: plugin fork, native channel, a smaller documented surface | allowed with a **probe** (a version, plugin presence, a failing call), never a platform name; the task stays reachable |
| **Exclusion** | A platform loses what every other platform can do: `return null`, an early return, a hidden entry point, an empty placeholder | forbidden by rule 1; if it is ever right the product owner decides, and rule 5 declares it |

Four questions, the first "no" decides:

1. After the branch, can a user on every platform still complete the same task?
   If not, it is an exclusion.
2. Does the branch choose an idiom, or does it decide whether the feature exists?
   Existence is an exclusion unless a probe proves the API absent.
3. Is it an allowlist on a probe (`iOS 26+`, `plugin loaded`), or a denylist of
   platform names? A denylist is an exclusion: a platform added tomorrow must be
   in by default.
4. Can this repository verify or test the reason — a version, a capability, a
   failing call — or is it a sentence in a comment? Comment-only is an exclusion:
   comments rot. `update_service.dart` justified its gate with "GitHub Releases do
   not publish macOS or HarmonyOS artifacts"; releases already carried the HAPs,
   and signed DMGs were attached days later, while the gate outlived both.

Heuristic: **delete the branch and watch what happens.** Only the look changes →
idiom, keep it. The feature comes back → exclusion, the branch is the bug. A call
fails on that platform → capability, replace the platform name with a probe.

Good: macOS reaches the same actions through `DesktopShell` plus a native menu
hook (idiom); OHOS gets a plugin fork instead of a disabled control (capability).

Bad: `if (isLinux()) return const SizedBox.shrink();` standing in for a feature
(exclusion).

## Two Flutter SDKs

The project requires **two separate Flutter SDK checkpoints** depending on the build target:

- **Upstream Flutter** (`~/dev/flutter`) — for Linux, Android, iOS, macOS, Windows, web builds. The OHOS fork's gen_snapshot crashes on Linux x64 AOT.
- **OHOS Flutter fork** (`~/dev/flutter_flutter`, channel `ohos`) — required for `flutter build hap`. Stock Flutter has no OHOS engine.

The `.envrc` (managed by direnv) points `PATH` at the OHOS fork by default. Build scripts in `scripts/` enforce the correct SDK.

## Build Commands

```bash
# Day-to-day dev (uses whichever SDK is on PATH)
flutter pub get
flutter run              # run on connected device/emulator

# Release artifacts are built by CI: release.yml calls one workflow per platform
# (android-release.yml, linux-release.yml, windows-release.yml, ohos-release.yml,
# dispatch-ios-release.yml). The one you can build locally is the OHOS hap:
scripts/build-unsigned-hap.sh
```

OHOS signing material is injected from env vars (`OHOS_*`) via `ohos/scripts/generate-build-profile.mjs`. Copy `.envrc.example` and fill in your DevEco-encrypted passwords.

## Lint & Test

```bash
flutter analyze          # static analysis (flutter_lints)
flutter test             # run all tests
flutter test test/assignment_service_test.dart   # single test
```

## Architecture

### Service layer (`lib/services/`)

All services are created in `main.dart`, wired together manually (no DI framework), and provided to the widget tree via a single `ServiceProvider` (InheritedWidget). Access with `ServiceProvider.of(context)`.

Key services:
- **AuthService** — primary account ONLY: GeekPie Uni-Auth (Casdoor) SSO login via `UniAuthService`, SSO token refresh, logout cascade. Owns the SSO identity session (`UserSession` with `geekpieToken`/`geekpieRefreshToken`). It deliberately knows nothing about CASTGC/CpDaily — `UserSession` has no `tgc`/`cookies`/`sessionToken`/`tenantId` fields.
- **UniAuthService** — Casdoor OAuth: `login()` exchanges an authorization code for an `SsoTokens` bundle (access + refresh + expiry); `refresh()` rotates them. iOS, Android, macOS and OHOS sign in through the shared in-app `UniAuthWebViewPage` on the root navigator; Windows/Linux/web use the SDK's own flow. Login entries call `startUniAuthLogin()` (`lib/widgets/uni_auth_login.dart`), which shares one in-flight login.
- **ScheduleService** — semester list, course table, term-begin date; CpDaily cookies from the eGate binding (`ThirdPartyAuthService.egateCookies()`); auto-retries with `renewEgateBinding()` on 401
- **AssignmentService** — aggregates deadlines from Blackboard + exam table (both via the eGate binding's CpDaily session), Gradescope, and Hydro (third-party tokens); merges per-platform results so a single platform failure doesn't wipe others
- **ThirdPartyAuthService** — bind/unbind/auto-renew for Gradescope, Hydro, **and eGate**. The eGate binding (`ThirdPartyPlatform.egate`) is the SINGLE source of CASTGC / CpDaily session in the app: `hasEgateBinding`, `egateBinding`, `egateCookies()` (always appends `CASTGC=<tgc>`), `egateStudentId`, `renewEgateBinding()` (renews via `/api/auth/renew` and persists back). Every campus-system feature (schedule, blackboard, exam, oa-gym, ecourse/student-leave webviews) reads its CpDaily session through these accessors, never from `AuthService.session`.
- **StorageService** — wraps `FlutterSecureStorage` (credentials) + `SharedPreferences` (caches, settings). **Important:** imports `flutter_secure_storage_ohos` (a hard fork), NOT the upstream `flutter_secure_storage` facade
- **UpdateService** — the settings page's version tile calls GitHub's `releases/latest` and offers a newer release with its changelog; the update action opens the release page. `utils/product_version.dart` owns the comparison (a candidate ranks below the release it leads to, and `+B` is not part of a version). Deliberately independent of our backend, so it still answers when the API does not, and it needs no account
- **ThemeService** — unified `TpColors` (`ThemeExtension`) + `TpTokens` across all platforms, theme mode persistence (Light / Dark / AMOLED), default TechRed accent with optional System accent (Android dynamic / iOS System Blue)

### Design System & Visual Rules (`docs/DESIGN_SYSTEM.md`)

All UI work must follow `docs/DESIGN_SYSTEM.md`:
- **Unified content layer, platform-native shell**: page content uses `lib/theme/` (`TpTokens`, `TpColors` via `context.tpColors`, `TpTypography`, `TpIcons`) and `lib/widgets/design_system/` identically across iOS, Android, OHOS, and Desktop. Platform-native chrome (iOS 26 Liquid Glass bars, SF Symbols, haptics, `DesktopShell`, `Adaptive*` controls) stays strictly at the shell/control boundary.
- **No style drift in migrated pages**: never introduce raw `Color(0x...)`, `Card.outlined`, `Card.filled`, direct `isIos()` / `usesIosLiquidGlass()` visual branches, or non-token `BorderRadius.circular(...)` values in pages guarded by `test/architecture/design_system_guard_test.dart`.
- **Icons**: use `TpIcons` (`flutter_lucide`, pure Dart font asset with `@staticIconProvider`) for in-page icons; keep SF Symbols only on iOS native shell bars.
- **Campus card bridge**: `GpColors.fromTheme` inherits directly from `TpColors`; keep `campus_card` QR/card-mat safety tokens intact.

### Auth model boundary (important)

There are two distinct account tiers — do not cross them:
- **Primary account** = GeekPie SSO (Casdoor). Determines `auth.isLoggedIn` and user identity (userName). Produces NO CASTGC.
- **eGate binding** = a third-party account that holds the campus CpDaily session (CASTGC). Required by every campus-system feature. A user can be SSO-logged-in but have no eGate binding — such a user is "logged in" but cannot use schedule/blackboard/exam/gym/webview features until they bind eGate.

CASTGC must never be read off `AuthService.session`. Always go through `ThirdPartyAuthService.egateCookies()` / `egateStudentId` / `renewEgateBinding()`.

### Boot sequence (`main.dart`)

1. Synchronous: hydrate all caches from local storage (critical path — no network).
2. `runApp` immediately with cached data.
3. Unawaited background: renew tokens (main + third-party in parallel), then fan out schedule/assignment fetches.

### Navigation (`lib/widgets/app_shell/`)

Responsive shell: `DesktopShell` (sidebar, >=600px; collapsible >=960px) or `MobileShell` (bottom nav). Page transitions use `FadeThroughTransition`.

On iOS each tab owns its own `Navigator`, so `pushAdaptivePage` lands inside the selected tab and the tab bar stays on screen; tapping the selected tab pops it to its root, then scrolls it to the top. Anything that must cover the tab bar goes to the root navigator: `pushAdaptivePage(..., rootNavigator: true)` for an immersive page (the ELRC player), `useRootNavigator: true` for a bottom sheet. The campus card is the exception: it is pushed inside the tab, keeps its own `Navigator` (with a `CNTabBarRouteObserver`, so the tab bar hides while one of its sheets is up), and wraps those sheets in `ApplePinnedHeaderLayout.sheetInsets` so they clear the home indicator rather than the hidden bar. The bar is part of the safe area, as in a `UITabBarController`: `MobileShell` sets `MediaQuery.padding.bottom` to the height it covers, so content may scroll under it but must end above it. A scroll view with an explicit `padding:` has to add that itself — `AppShellMetrics.bottomContentPaddingOf` in TechPie pages, `ApplePinnedHeaderLayout.contentBottom` in the campus card feature, a bottom `SafeArea` around a WebView. A page whose mode needs bottom actions (selection) takes the tab bar's place rather than stacking a second bar: `AppShellTabBar.maybeOf(context)?.hide()` collapses the bar (kept mounted) and drops it from the safe area until the returned hold is released.

### Platform adaptation (`lib/utils/platform.dart`)

iOS Liquid Glass (iOS 26+) vs legacy iOS chrome is detected at boot from `cupertino_native_better`'s `PlatformVersion.iosVersion`. Helper functions `isIos()`, `usesIosLiquidGlass()`, `usesLegacyIosChrome()` gate UI branches throughout the app.

### Features / WebView (`lib/models/feature.dart`)

Campus web services (ecourse, student leave, etc.) are opened in an in-app WebView with injected CASTGC cookies sourced from the eGate binding (`ThirdPartyAuthService.egateCookies()`). The `Feature` model declares `FeatureMode.native` vs `FeatureMode.webviewWithCookie`.

## Releasing

One version source: `pubspec.yaml`'s `version: X.Y.Z[-rc.N]+B`. Nothing else
declares a version — the OHOS `AppScope/app.json5` is generated from it at build
time, Android/iOS/Windows/Linux derive their stamps from it, and every tag a
release creates must agree with it.

- `X.Y.Z` — what users see: the settings tile, the store listing, `versionName`
  and `CFBundleShortVersionString`.
- `+B` — the build number: one global counter, never reused or reset, landing as
  Android's `versionCode` and iOS's `CFBundleVersion`.
- `-rc.N` — the candidate ordinal, derived from the tags at release time; never
  written by hand.

| Channel | Started by | Release name | Ships |
| --- | --- | --- | --- |
| candidate | `release.yml` dispatched on `master` | `X.Y.Z-rc.N` | GitHub pre-release: Android APKs (arm64 and arm32 splits, universal), Linux AppImage + Flatpak + `tar.gz`, Windows zip, unsigned OHOS hap and app pack; iOS goes to TestFlight |
| stable | merging the release PR `prepare-release.yml` opens | `X.Y.Z` | the same artifacts as a GitHub Latest release, plus the `techpie-bin` Arch package |

### The flow

1. **Version and notes.** Write `version:` in `pubspec.yaml` and a `## [X.Y.Z]`
   section in `CHANGELOG.md`. For a stable release, `prepare-release.yml`
   proposes the line instead. Nothing else carries a version, and a release
   without notes is refused.
2. **Ask for the release.** A candidate is `gh workflow run release.yml --ref
   master -f version=X.Y.Z+B` — stated in full, build number included, and
   required there, because a dispatch on `master` has no other way to say what it
   is for. A stable release is `prepare-release.yml`, whose PR is then merged —
   that merge is the release.
3. **The plan gates before anything is tagged.** It refuses a build number that
   already shipped, a candidate on a line that already went stable, an `-rc.N`
   that disagrees with the derived ordinal, missing notes, and a `pubspec.yaml`
   that disagrees with the version the release is for — `release/X.Y.Z` names the
   line (its build changes between builds of the same line), and
   `-f version=X.Y.Z+B` must match base and build exactly. The tag, the artifact
   names and the store version therefore cannot be three different numbers.
4. **The same run verifies the commit**: `flutter analyze` and `flutter test` on
   exactly what will be tagged.
5. **Tag.** CI pushes `v<name>+B` and `ios-vX.Y.Z+B`; a hand-made tag is
   forbidden (see Hard rules).
6. **Build and publish.** A draft release opens first, the platform jobs attach
   their artifacts, and `publish` flips it public last with one SHA-256 block.
   Google Play and App Store Connect uploads stay manual; on AppGallery only the
   test channel is automated (behind the `ohos` environment approval), and the
   全网 version is a separate dispatch.

```bash
# candidate: version + notes, push, dispatch
$EDITOR pubspec.yaml CHANGELOG.md      # version: 1.1.2+39
git commit -am "chore(release): 1.1.2 candidate"
git push origin master
gh workflow run release.yml -R HeZeBang/TechPie-flutter --ref master -f version=1.1.2+39

# stable: CI cuts release/X.Y.Z and proposes the bump; merging that PR releases it
gh workflow run prepare-release.yml -R HeZeBang/TechPie-flutter --ref master -f version=1.1.2
```

### Checking a version before you dispatch

`scripts/release-plan.mjs` is the same policy the plan job runs, and it runs
standalone (`node scripts/release-plan.mjs --ref master`) to show what a dispatch
would release — the same thing the workflow prints into its run summary before it
tags anything. A stale `version:` is spotted and fixed with it, never guessed:

```bash
node scripts/release-plan.mjs --check          # against published tags: version line / build number / suggestion
node scripts/release-plan.mjs --check --strict # same, but exits 1 when a release from here would be refused
node scripts/release-plan.mjs --require-version 1.1.2 --ref master   # the hard gate prepare-release.yml uses
```

`--check` never blocks: a `master` version line that lags the newest stable is a
**legal about-to-release state** (that line has not opened a new version yet). It
only prints, side by side, the `X.Y.Z` in pubspec against the newest stable
version, `+B` against the highest published build, and the number to write; the
`chore: bump version` commit copies that number. `--require-version` is the gate:
releasing an **older** version line from `master`, or re-shipping an `X.Y.Z` that
already went out as stable, is refused (maintaining an old line goes through a
branch such as `release/1.0.1`; rebuilding a stable version goes through
`release/X.Y.Z` with a higher `+B`). `prepare-release.yml` runs both steps —
report, then gate — so the numbers are visible before the PR is prepared and the
proposed version is always legal.

The same gate has a matching candidate rule: dispatching a version line on
`master` that is **older than the newest stable** is refused by `release-plan`
outright — a candidate is "the line that has not been frozen yet", and anything
else would produce the rc of an already published line, such as `1.0.1-rc.10`.

### Hard rules

Not preferences — the pipeline refuses work that breaks them, and breaking one by
hand corrupts the record the next release is computed from:

1. **`pubspec.yaml` is the only version source.** Never declare a version, a build
   number or an `-rc.N` anywhere else (no hand-made tags, no `--build-name` that
   disagrees, no store-side override).
2. **A build number is never reused and never reset** — not at a major bump, not
   per version line, not per year. Play requires the versionCode to increase for
   the application as a whole and App Store Connect requires CFBundleVersion to
   increase inside a train, so the counter only ever goes up.
3. **Never create or delete a release tag by hand.** Tags are the ledger the plan
   reads to decide what comes next; a hand-made tag is either refused by the
   platform workflows or, worse, taken as history. Deleting a release *object* is
   fine; deleting its tag is not.
4. **A release always ships notes.** `CHANGELOG.md` must carry a non-empty
   `## [X.Y.Z]` section before anything is tagged: the tag annotation is built
   from it and the release page from the annotation.
5. **Releases come from `master` (candidates) or `release/X.Y.Z` (stable), and
   nothing else.** A push to a release branch publishes only when it moves the
   `version:` line.
6. **Merging the release PR is the release.** Do not push a version-line change
   onto a release branch unless that is exactly what you mean.
7. **Every published artifact is named by one grammar** —
   `TechPie-<version>-<platform>-<arch>[-unsigned].<ext>`, where `<version>` is
   the release name (`1.0.1`, `1.0.1-rc.2`) and never the build number, and the
   release *title* is `v<version>`. See [Artifact names](#artifact-names).

### The numbers

- `X.Y.Z` is the product version, and the only number a user ever sees.
  **MAJOR** — a change users cannot ride through on their own: an account must be
  re-bound or re-authenticated, the cloud-sync envelope breaks, a platform floor
  moves up. **MINOR** — a new user-visible capability: a campus service, a
  screen, a platform. **PATCH** — fixes and maintenance that add nothing a user
  can do. The 0.x line is over: `1.0.0` is the first version that promises this.
- `+B` is the build number: one counter for every platform, strictly greater than
  every build ever shipped. Play requires the versionCode to increase across the
  application and App Store Connect requires CFBundleVersion to increase inside a
  version train, so this single counter satisfies both. It is never reused and
  never reset at a major bump.
- `-rc.N` is derived, never invented: `N` is **which candidate of this version
  line this is**, counted from the tags, so `1.0.0+4` on `master` releases as
  `1.0.0-rc.2` when one `1.0.0` candidate already shipped. It is independent of
  `+B`: the build number is a global counter, the ordinal is per version line. A
  suffix written in pubspec is accepted only when it says exactly what the plan
  derived (`1.0.0-rc.2+4`); anything else is refused, so pubspec and the release
  name cannot disagree.
- The suffix never reaches a platform version stamp: iOS rejects a
  `CFBundleShortVersionString` like `1.0.0-rc.4`, and Android is kept identical
  so that one release has one version everywhere. Stores and the in-app settings
  tile show `X.Y.Z`; `+B` tells two builds of it apart.
- `release-plan.mjs` enforces all of the above before anything is tagged: a build
  number that is not above the highest released one (the refusal names the number
  to write), a leading zero anywhere in the version, a number above Play's
  2100000000 ceiling, an `-rc.N` that disagrees with the derived ordinal, and a
  `version:` line with anything after the number all stop the run.

### What publishes a release

Two entries, both deliberate:

| Entry | What decides | Channel | Release name |
| --- | --- | --- | --- |
| merging the release PR (`prepare-release.yml` → PR → merge) | that merge's push, and only when it *moves* `version:` | stable | `X.Y.Z` |
| `gh workflow run release.yml --ref master -f version=X.Y.Z+B` | the dispatch itself | pre-release | `X.Y.Z-rc.N` |

That gate is the difference. A push to `release/**` publishes only when it moves
the `version:` line: merging the release PR does, cutting the release branch does
not, and neither does a later fix pushed to a frozen line. A base that is missing,
all zeros or unreadable also answers "did not move" — the safe way round, since a
release that did not happen can be asked for again and an unintended one cannot be
taken back.

A ref that is neither `master` nor `release/X.Y.Z` is refused, so a mistyped
branch cannot publish from an arbitrary commit. Releasing the same commit twice is
a no-op (the tags already point there); a build number that shipped before is
refused.

`release.yml` only plans and tags; the platform builds are reusable workflows it
calls, because a tag pushed with `GITHUB_TOKEN` does not trigger tag-based
workflows. Nothing is tagged until the commit being released passes
`flutter analyze` and `flutter test` inside that run (`analyze.yml` passing on
the same commit proves nothing — GitHub does not order workflow runs).

A release branch declares exactly the version it freezes: `release/1.0.1` must
carry `1.0.1+B`, with no suffix, and a mismatch is refused rather than guessed.
It is therefore one version train — a higher `+B` on the same branch republishes
`1.0.1` as a new build (the path for a store resubmission), and the next patch
line is a new branch (cut from the old one, so the fixes travel with it). A build
number is never reused, so a stable release lands one above the last candidate
that actually shipped.

### Choosing the channel

| You want | Do | CI publishes |
| --- | --- | --- |
| nothing yet — docs, CI, refactors | leave `version:` alone | nothing |
| a candidate testers can install | bump `+B` on `master`, write the notes, dispatch on `master` with `-f version=X.Y.Z+B` | `X.Y.Z-rc.N` |
| another candidate | bump `+B` again, dispatch again with the new `-f version=X.Y.Z+B` | `X.Y.Z-rc.(N+1)` |
| the version users get | `prepare-release.yml` on `master`, review the PR, merge it | `X.Y.Z` |
| a rebuild of the same stable version | `prepare-release.yml` on the release branch, merge | `X.Y.Z`, new build |
| the next patch line | `prepare-release.yml` on the old release branch, with the new `X.Y.Z'` | `X.Y.Z'` |

Tags are never part of the decision and never made by hand: every release —
candidates included — is planned, verified (`flutter analyze`, `flutter test`),
tagged `v<name>+B` / `ios-vX.Y.Z+B`, built, and published by CI in that order.
A candidate is an rc only because it is a build number of a version line that has
not been frozen yet; freezing it is what makes the same numbers a release.

The commands are in [The flow](#the-flow). `prepare-release.yml` cuts
`release/X.Y.Z` at `master` and opens `release-prep/X.Y.Z` → `release/X.Y.Z`:
merging that PR is the release, because that push moves `version:`.

The release PR carries the version line, not the notes: the notes are reviewed
where they live, in `CHANGELOG.md`, and `prepare-release.yml` refuses to open a
pull request for a version with no (or an empty) section. Re-running it rewrites
the same branches and updates the same PR, so the loop for "the notes are wrong"
is: fix `CHANGELOG.md` on master, run it again.

When the line's version already equals what is being released — releasing a line
whose candidates were skipped — there is nothing to bump: the branch is still cut
and the run tells you to publish it with `gh workflow run release.yml --ref
release/X.Y.Z`.

Preview a dispatch with `-f dry_run=true` (it still checks the intent, runs
`flutter analyze` and `flutter test`, but tags and builds nothing), and re-run a
single platform for an existing tag with
`gh workflow run android-release.yml -f tag=v1.0.0+5`
(`ohos-release.yml` takes `release_tag` instead of `tag`).

### Release notes

`CHANGELOG.md` is where a release says what changed, and it is a gate rather than
a nicety: `release-plan.mjs` looks up `## [<product version>]` before anything is
tagged and refuses the release when that section is missing or empty.

- Sections are keyed by **product version**, not by release name: every candidate
  of a line and the stable release that ends it share one section, because the rc
  ordinal is derived at release time and nobody could write its heading in
  advance.
- The lookup is exact. Taking "the newest section" would publish the wrong notes
  the first time the file is out of order, so a missing section is a refusal —
  which is also why `## [Unreleased]` does not work: notes belong under the version
  they ship as.
- The tag job copies the section into the tag annotation's body (its subject stays
  `TechPie X.Y.Z[-rc.N]`), and the GitHub release page is built from that
  annotation. The notes a user reads are therefore the ones that were reviewed,
  and the tag keeps them even if the release page is edited later.

### When it does not happen

- **Refused at the plan** (missing notes, a build number that already shipped, a
  branch that does not match its version): nothing is tagged and nothing is built.
  Fix the cause first — and for a merge that already landed, run
  `gh workflow run release.yml --ref release/X.Y.Z` afterwards, because the fixing
  push moves no version line and would publish nothing on its own.
- **A platform build was cancelled or failed after the tag was made**: the tag
  stays (the ledger, and the build number is spent). Re-run that job with
  `gh run rerun <run-id> --failed` — but note that this re-runs only the failed or
  cancelled jobs, so the `publish` job, which was *skipped* because of them, does
  not come back with them. Publish by hand afterwards, with the same two flags the
  job computes:
  `gh release edit <tag> --draft=false --prerelease=<true|false> --latest=<true|false>`
  (a candidate is `prerelease=true latest=false`). Re-dispatching `release.yml`
  instead is a no-op: the plan sees the tags already at that commit and skips.
  **A re-run rebuilds that tag's commit, so it can only recover a transient
  failure.** A fix to a workflow — a missing build dependency, a wrong apt
  package — cannot reach a tag that is already cut: bump `+B`, fix, and release
  again. That is what 1.0.1-rc.2 cost: its Linux build died on a missing
  `libwebkit2gtk-4.1-dev`, its Windows job on a shared concurrency group, and its
  OHOS attach on an HTTP 500 from the upload service, all three of which are
  fixed for the next candidate rather than for it.
- **A published release is wrong**: supersede it with a higher build number.
  Deleting the release object is fine; deleting its tag is not, because the next
  release would then be free to reuse the number.
- **A dispatch that asks for nothing** (`skip=true`: the tags already point at that
  commit) is a no-op by design.

### Triggers

`release.yml` has exactly two entries: a push to `release/**` (the merged release
PR) and `workflow_dispatch` (candidates, and anything that has to be asked for
again). `prepare-release.yml` is dispatch-only and only ever opens a pull request
— it builds and publishes nothing. `analyze.yml` stays the push/PR gate that keeps
master green; it never publishes.

Every other workflow is called, never tag-triggered: `android-release.yml`,
`dispatch-ios-release.yml` and `ohos-release.yml` expose `workflow_call` (the
release run drives them) and `workflow_dispatch` (replay one platform for an
existing tag). Two reasons. A tag pushed with `GITHUB_TOKEN` cannot start a
workflow run at all, which is why `release.yml` calls them instead of waiting for
the tags it just pushed. And a tag pushed by hand is exactly what this policy
forbids — it must not be able to start a release.

The release object is opened as a **draft before any platform builds**, and
`publish` flips it public last. That ordering is what lets Android, iOS and OHOS
build in parallel while each attaches what it produced, and it is GitHub's own
recommendation once immutable releases are enabled (a published release refuses
new assets). It also keeps a half-assembled release from notifying watchers. A
release is published in whatever repository runs the workflow
(`HeZeBang/TechPie-flutter` today), so a run in a fork publishes there.

Repository settings that back this: `android-release` is declared by the signing
job but carries **no protection rules, deliberately** — every release is already
a human act (a dispatch, or merging the release PR), so an approval rule would add
a click without adding a check, and the deployment log is what records who did
what. Add one if the project grows maintainers who should sign off:

```bash
printf '{"reviewers": [{"type": "User", "id": <id>}], "prevent_self_review": false}' | \
  gh api -X PUT repos/HeZeBang/TechPie-flutter/environments/android-release --input -
```

(An empty `reviewers` array clears it again. It has to be sent as JSON: a
`-F reviewers=[]` flag is silently ignored.)

The signing material is **repository-scoped** today, so the environment restricts
nothing yet — any workflow in this repository, including one on a collaborator's
pull request, can read `ANDROID_KEYSTORE_BASE64`. Moving the four `ANDROID_*`
secrets into it (`gh secret set ANDROID_KEYSTORE_BASE64 --env android-release`,
once each, values in hand) narrows that to the job that declares the environment,
which is the reason the declaration is there at all.

Immutable releases are still off: the draft order above is what makes them safe,
so switch them on once one release has shipped through it.

One thing to know before enabling required status checks on `master` or
`release/**`: `prepare-release.yml` opens its pull request with `GITHUB_TOKEN`,
and a pull request opened with that token starts no `pull_request` runs (the same
recursion rule that stops CI-pushed tags from triggering workflows). Today that
costs nothing — neither branch is protected and no checks are required — but the
moment a check is required, the release PR could never go green. The fix is to
open it with the GitHub App the iOS dispatch already uses
(`RELEASE_APP_CLIENT_ID` / `RELEASE_APP_PRIVATE_KEY`), granted `contents: write`
and `pull_requests: write` on this repository.

### Tags

CI creates two annotated tags per release, both carrying the changelog:

| Tag | Names | Consumed by |
| --- | --- | --- |
| `v1.0.0-rc.2+5`, `v1.0.0+6` | the release | the Android build, the GitHub release (APKs, then the OHOS hap) |
| `ios-v1.0.0+5` | the same release in iOS's shape | the dispatch to `CNDY1390/TechPie-release` |

The release tag has no platform prefix because its artifacts are the Android APKs
and the OHOS hap — iOS is signed and shipped to TestFlight by the private
workflow — and it keeps the release name, so the tag alone says which candidate
shipped. The iOS tag keeps its prefix because that private workflow validates
exactly `ios-vX.Y.Z+B`, and it cannot carry the suffix because
`CFBundleShortVersionString` forbids it — so that tag alone does not say whether
the build was a candidate; the release tag does. Do not create either tag by
hand: a tag that disagrees with pubspec is refused, and the plan reads tag
history (the older `android-v…` tags included) to keep `+B` above every build
already shipped.

The platform workflows check the tag once more before building: it must name a
commit reachable from `master` or a `release/*` branch. Master alone is not
enough — a stable release's version bump lives only on its release branch, and a
commit on neither ref must not be publishable.

The `ios-vX.Y.Z+B` tag is transitional, and the plan is to end up with the single
`v…` tag. Nothing here can finish that: the private signing workflow validates
`ios-vX.Y.Z+B` today, so the second tag stays until that validator accepts
`vX.Y.Z+B`. The switchover is then small — the `ios` job passes
`needs.plan.outputs.tag` instead of `tag_ios`, `tag_ios` disappears from the
plan, and `highestIosCode` goes with it, because the global build number already
satisfies App Store Connect's per-train rule.

### Artifact names

One grammar for everything a release publishes:

```text
TechPie-<version>-<platform>-<arch>[-unsigned].<ext>

<version>  the release name — what the title says after its `v`. A stable
           release is `1.0.1`, a candidate is `1.0.1-rc.2`, so two candidates of
           one version ship files a downloader can tell apart. The build number
           is in no file name: `+B` is global history, not a version, and the tag
           is where it lives.
platform   android | linux | ohos | ios | macos | windows
arch       universal | x86-64 | arm-64 | arm32v7 | arm64v8
           Android and OHOS use ABI tokens (arm64-v8a -> arm64v8,
           armeabi-v7a -> arm32v7); desktop 64-bit ARM is arm-64; universal is
           one file for every architecture of that platform.
-unsigned  only when nothing signed it: the OHOS hap and App Pack we build here,
           and any iOS build the private signing repo hands back unsigned.
ext        android   apk | aab
           linux     AppImage | deb | rpm | tar.gz | zip
           ohos      hap | hsp | app.zip
           ios       ipa | app
           macos     dmg | app | tar.gz | zip
           windows   exe | msi | zip
```

The shape, with this line's release name:

`TechPie-<version>-<platform>-<arch>[-unsigned].<ext>` names today are
`TechPie-1.0.1-rc.2-android-arm64v8.apk`, `-android-arm32v7.apk`,
`-android-universal.apk`, `-ohos-arm64v8-unsigned.hap`,
`-ohos-arm64v8-unsigned.app.zip` (+ `.sha256` each), `-linux-x86-64.tar.gz`
and `-windows-x86-64.zip`; `<version>` is whatever the tag
says, so the next attempt at this line names its files after its own release name.

**Every attempt consumes an `rc.N`.** The ordinal is the highest `-rc.N` among the
tags of that base plus one (`release-plan.mjs` → `highestRcOrdinal`), so a
candidate that dies before publishing still advances it: 1.0.1-rc.2's failure left
the next candidate at 1.0.1-rc.3. Retrying means bump `+B`, push, dispatch — never
write `-rc.N` into pubspec by hand, because the plan refuses a declared suffix that
disagrees with the ordinal it derived. A *local* `release-plan.mjs` run needs
`git fetch --tags` first: with stale tags it answers about a different candidate
than CI will.
macOS and iOS attach nothing to a release — iOS goes to TestFlight through the
private signing repo. Adding a platform means adding a row above, not inventing a
name.

The universal APK's versionCode is the build number itself, while the splits carry
ABI×1000 + B (arm32 1000+B, arm64 2000+B, measured on the shipped APKs). Replacing
a split install with the universal one is therefore a downgrade Android refuses —
uninstall first. It is also the only Android artifact that covers x86_64, which is
what it is for.

Where each name comes from, so workflow and script cannot drift: the tag-to-name
rule lives in exactly one place, `scripts/release-name.sh`, which the Android,
Linux and Windows jobs call and `scripts/build-unsigned-hap.sh` falls back to —
that script reads `RELEASE_NAME`, then the release tag it is checked out at, then
pubspec. One string, the same one the release is titled with.

The release **title** is that release name with a `v` in front — `v1.0.1-rc.2`,
`v1.0.1` — taken from the tag annotation's subject, so the title, the annotation's
first line and what `gh release view` reports are one string. The **tags** keep
the build number (`v1.0.1-rc.2+5`): two builds of one version have to stay
distinguishable in git, and the file names deliberately do not try to.

### Operating the pipeline

- CI signs and publishes every platform's artifacts, and now also pushes the OHOS
  pack to AppGallery Connect. **Uploading to Play and the App Store is still
  manual**, from those artifacts. Android
  gets three APKs (arm64 and arm32 splits plus a universal one), Linux a `tar.gz`
  of the bundle, Windows a `zip` of the release directory, OHOS the unsigned hap.
  The `publish` job waits for all of them and is what writes the SHA-256 block —
  once, over every asset, since a platform job only knows its own files. The
  Android signing material lives in the `android-release` environment; the iOS
  dispatch needs `RELEASE_APP_*` and the signing repo.

- **AppGallery** (`ohos-appgallery.yml`, called by `release.yml` after the OHOS
  job, and dispatchable on its own with `-f tag=v1.0.5-rc.1+20`) closes that loop
  for OHOS: it downloads the *unsigned* `.app` the release already carries,
  verifies its sha256, signs it with the release certificate, checks that signing
  changed no payload entry, and pushes it through `scripts/agc-publish.mjs`. The
  channel follows the release name — `X.Y.Z-rc.N` goes to the **test** channel
  (releaseType 6), `X.Y.Z` to the general-availability one (releaseType 1) — but
  **only the test channel runs by itself**: a release workflow call on a stable
  tag resolves `skip=true` and the job never starts. Publishing 全网 is a dispatch
  of this workflow with that tag, because its submission needs a TV filing number
  (视听备案号), a description no script can invent and a test account, and no
  release should reach the store as a side effect. Whichever channel runs submits
  for review, because an unreviewed version cannot be installed. Three write
  levels are separate because only one is reversible: `publish=false` reads AGC and
  writes nothing, `publish=true` uploads and stops at pending submission,
  `submit=true` adds the review request.

  智慧屏 is out of the submission on every path: the HAP declares
  `phone, tablet, 2in1` (`ohos/entry/src/main/module.json5`), the test version
  already omitted deviceType 8, and the 全网 version's app record is rewritten
  without it before upload. The review refused the big-screen build for a missing
  视听备案号 and a privacy dialog that cannot open there, so it stays out until
  that filing exists. A version is also refused when it carries no test account
  (`AGC_TEST_USER` / `AGC_TEST_PASSWORD`): the script now stops before uploading
  instead of shipping a submission the reviewer cannot sign in to.

  The job runs behind the **`ohos` environment**, whose required reviewer is what
  turns a run into a store action, and it is deliberately not a `needs` of
  `publish` — a store approval must not hold up the GitHub release. It needs, on
  that environment: secrets `OHOS_STORE_B64`, `OHOS_CERT_B64`,
  `OHOS_PROFILE_B64`, `OHOS_STORE_PASSWORD`, `OHOS_KEY_PASSWORD`,
  `AGC_CLIENT_ID`, `AGC_CLIENT_SECRET`, `AGC_APP_ID`, and variables
  `OHOS_KEY_ALIAS`, `OHOS_SIGN_ALG`. The pack is the one from the tag, never a
  rebuild: a rebuilt pack has different bytes, and what gets signed has to be what
  shipped. AGC answers a business refusal with HTTP 200 and a `ret.code`, so the
  scripts surface that code instead of pretending success — `errorCode 991` on the
  package compile is "invalid package, possibly unsigned", which is exactly what
  an unsigned upload produces. `newFeatures` is capped at 1000 characters
  (`ret.code` 203489281, "size must be between 0 and 1000"), and the refusal
  comes *after* the package is attached, so `agc-publish.mjs` trims the changelog
  section to that limit instead of to 1024.

  A **test** version needs one record the Publishing API cannot write. The age
  rating lives per version serial (`srvSerialNo` = the versionId), not per app: the
  app answers a questionnaire once (`contentRate`, here `{"HW":"3+","ClassInd":"L"}`)
  and the console copies it onto each version. A version created by API has no such
  record, and the submit is refused with
  `[AppGalleryConnectAppMetaInfoService]contentRating in amis is invalid`.
  `extInfo.contentRating` on the version PUT is accepted and ignored (measured on
  v1.0.4-rc.1+19), and `POST /api/publish/v2/app-age-rating` only rates the app for
  `releaseType` 1/7 — never 6, the test channel. So the test version's rating is
  confirmed in the console (Distribution → Version information → Test version →
  Content rating) once per version; the workflow stops at pending submission with
  exit 2 and says so. The general-availability channel needs nothing extra: its
  rating is the app's.
- **One concurrency group per platform.** Group names are repository-wide and a
  group holds only one *pending* entry, so platform workflows that share a group
  cancel each other's queued jobs: 1.0.1-rc.2's Windows job was cancelled one
  second after it started, before any step ran, because Linux and Android were
  queued in the same group. Hence `android-` / `linux-` / `windows-` / `ohos-` /
  `ios-` prefixes, and `cancel-in-progress: false` — which protects a *running*
  job, not a pending one.
- The `publish` job owns the "Latest" label: a candidate never takes it, and
  neither does a maintenance line published after a newer one. A release is
  labelled latest only when it is stable and its `X.Y.Z` is not older than the
  release GitHub currently calls latest.
- **F-Droid**, should we ever ship there: F-Droid builds from the tagged commit
  with its own `flutter build apk --release` and takes the version from
  `pubspec.yaml`, so its metadata wants
  `UpdateCheckMode: Tags v[0-9.]*\+[0-9]+$` — plain `Tags` would read a
  candidate's build number as the current version — and no `subdir:` (our
  pubspec.yaml is at the root). Its rebuild is unsplit, so its versionCode is
  `+B` while ours are `ABI×1000 + B` (arm32 `1000+B`, arm64 `2000+B`, measured on
  the shipped APKs), and the two channels sign with different keys anyway, so a
  user cannot move between them without reinstalling.
- There is no freeze switch: a release waits for its dispatch, so merging a
  version bump publishes nothing on its own.
- **OHOS**: each release also publishes two unsigned packages — the hap you install
  on a device (`TechPie-<release name>-ohos-arm64v8-unsigned.hap`) and the App Pack
  AppGallery publishes (`…-ohos-arm64v8-unsigned.app.zip`, which holds that hap plus
  `pack.info`) — each with its sha256. The pack is a zip, uploaded under `.zip`
  because GitHub refuses a bare `.app` release asset; rename it back to `.app`
  before uploading to AppGallery. They are built by
  `scripts/build-unsigned-hap.sh` and `scripts/build-ohos-app.sh` with
  `OHOS_UNSIGNED=1`: the generator writes a profile with no signing material, so
  hvigor packs `-unsigned` artifacts while flutter exits non-zero looking for the
  signed ones, which is why both scripts judge the build by the artifact rather
  than by its exit code. The *build* stays unsigned — the material is not on the
  runner — and the signature is added afterwards by the AppGallery job (above)
  with the release certificate, which is why the upload takes the pack from the
  release and not from a fresh build.
  The toolchain reaches CI as a container image, not as a self-hosted runner:
  `ci/Dockerfile.ohos-buildenv` bakes the OHOS Flutter fork and the DevEco
  command-line tools — neither can be installed on a hosted runner, because the
  HarmonyOS SDK sits behind a Huawei developer login and the fork is ~2 GB of git
  history — `ci/publish-buildenv.sh` stages what the developer machine has and
  pushes it to a private GHCR package, and `ohos-release.yml` pulls it with
  `container:`. The job therefore runs on a stock `ubuntu-24.04`, and there is no
  `OHOS_CI_ENABLED` / `OHOS_CI_RUNNER` to configure. The tag is derived, never
  hand-written: `<cli version>-<fork version>-r<digest of the recipe>`, where the
  digest is the Dockerfile with comments stripped. Half of what the image
  promises is the recipe, so upgrading either toolchain *or* changing what the
  image bakes means re-running `ci/publish-buildenv.sh` and copying the tag it
  prints into the workflow's `container.image`; the workflow pins that tag, never
  `latest`, so a release always names the toolchain and recipe it was built and
  tested against.
  Two things in that recipe are not size and not convenience: (1) the image
  **ships a valid `bin/cache/flutter_tools.stamp`**, because `flutter precache
  --force` calls `Cache.clearStampFiles()` and deletes it — without the stamp the
  job's first `flutter` invocation recompiles the tool, and in CI that rebuild is
  `pub upgrade`, which answers with a gitcode `418` when that host refuses the
  runner (it cost two 1.0.4 candidates; the Dockerfile therefore runs `flutter
  --version` *after* `precache`, and `ohos-release.yml` fails fast if the stamp is
  missing); (2) the image **bakes bare mirrors of the gitcode repos** and rewrites
  them with `url.<mirror>.insteadOf`, so the fork's `flutter_tools` overrides and
  the app's `fluttertpc_flutter_secure_storage` resolve without that host, at the
  commits the image was built from. gitee is not mirrored (it has never refused a
  runner and costs 536 MB); a host that starts refusing gets a line in that list,
  which changes the digest and therefore the tag.
  Two settings on the GHCR package are what let the job pull it, and neither is
  implied by the other: **Connect repository** (links the package to this repo) and,
  under **Manage Actions access**, **Add repository** — the documented way to let a
  workflow's `GITHUB_TOKEN` read it. Linking a package that was already published
  does *not* make it inherit the repository's permissions, so the second step is not
  optional. Symptom when either is missing: the job dies in `Initialize containers`
  with `docker pull … Error response from daemon: denied`, before any step of ours
  runs.
  Note: `flutter build hap` reports "Hvigor build failed to produce an hap file"
  for such a build — it looks for the `-signed.hap` the signing config would
  have produced. The script judges the build by the artifact instead.
  Also note: the OHOS toolchain rewrites `AppScope/app.json5`'s version fields
  from pubspec itself, and hvigor only accepts digits and dots in a versionName —
  left alone it flattens `1.0.0-rc.4` into `1.0.0.4`. `scripts/build-ohos-app.sh`
  and `scripts/build-unsigned-hap.sh` therefore pass `--build-name X.Y.Z
  --build-number B`, the same shape Android already uses and the only shape iOS
  allows (`CFBundleShortVersionString` forbids a suffix), so the store version is
  `X.Y.Z` on every platform and `+B` is what identifies a build.

## OHOS-Specific Gotchas

- Many upstream pub packages lack OHOS platform implementations. The OpenHarmony-SIG forks that add their MethodChannel bindings (`shared_preferences_ohos`, `path_provider_ohos`, `url_launcher_ohos`, `image_picker_ohos`, `flutter_secure_storage_ohos`) are **direct dependencies** in `pubspec.yaml`, not `dependency_overrides` — each pinned by its git `ref` (the four OpenHarmony-SIG forks added here are pinned by commit; `flutter_secure_storage_ohos` still tracks its branch). From Flutter 3.41 `findPlugins` resolves the registrant from `.dart_tool/package_graph.json` and only walks the root dependency closure, so an override-only implementation is never registered — its channel then throws `MissingPluginException` at boot and the app never reaches `runApp` (white start window). Adding such a fork means adding a `dependencies:` entry; check `GeneratedPluginRegistrant.ets` afterwards. The 3.27 fork scanned every package in `package_config.json` instead, which is why this used to work.
- Two Flutter SDKs ship this app: the platform workflows pin upstream **3.41.9**, and the OHOS build uses the fork **3.41.9+ohos-1.0.2**. The fork is a patch of that same upstream release (`3.41.9-ohos`), so the two are the same engine and the same Dart — a lockfile generated by either is byte-identical, which is what lets `pubspec.lock` be shared. Keep it that way when bumping: pin the platform workflows to the upstream release the fork is based on, or `Verify dependency graph` will fail in CI.
- `flutter_secure_storage_ohos` is NOT a federated plugin — it's a full fork with its own `FlutterSecureStorage` class. Importing the upstream package will crash on OHOS.
- The OHOS CI image (`ci/Dockerfile.ohos-buildenv`) still carries no C++ toolchain, although `ohos/entry/src/main/cpp/` is real native code (the bind tunnel's packet I/O): hvigor never compiles it, because the module ships `ohos/entry/libs/arm64-v8a/libecardbind_reader.so` as a committed prebuilt — no `externalNativeOptions` — which `ohos/scripts/build-ecardbind-reader.sh` rebuilds whenever that source changes, with a digest of the source embedded in the .so and asserted by `test/campus_card/architecture/ecard_bind_reader_artifact_test.dart`, so an edit that was never compiled cannot pass unnoticed. Dropping the toolchain is therefore worth its 4.7 GB (clang, its sysroots, the bundled cmake/ninja, and the 1.9 GB BiSheng compiler this build never selects); native code that has to be compiled *at build time* is the one thing that would need the block back. It still drops the previewer's device variant and HMS resource bundle, the linter/emulator/API-docs CLIs, and the Flutter fork's web SDK, to stay inside a hosted runner's disk budget. Two things that look droppable are not: the fork's 1.9 GB `.git` (`bin/internal/shared.sh` refuses to run without it, and the framework version comes from a git tag) and `openharmony/previewer/common` (the resource compiler dlopens `hms/toolchains/lib/libimage_transcoder_shared.so`, whose RUNPATH points into it; the image build asserts that chain resolves). The image has to be republished (`ci/publish-buildenv.sh`) and its new tag set in `ohos-release.yml` whenever the toolchain it carries changes, or a release keeps building with the old one.

## API Pattern

All services talk to a Node.js backend. Pattern: POST JSON with auth tokens, check `{success: true}`, handle 401 with token renewal + retry. Base URL is toggled by a `useLocalhost` setting in `StorageService`.
