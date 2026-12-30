---
docs-root: docs
---

# AGENTS.md

<!-- status-discipline-block:v3 BEGIN — managed by bootstrap-status-discipline skill; do not edit between sentinels -->

## ⭐️ Session Boot — MANDATORY

Before responding to the user's first message in any session:

1. Obtain the current state. If a `[status-inject]` section already appeared in this conversation, that **is** `./STATUS.yaml` — use it and do not read the file again. Otherwise read `./STATUS.yaml` yourself; if only the legacy `./STATUS.md` exists, read that instead — the next `/update-status` will migrate it to YAML.
2. Summarise it in **one line** before any other action: the active plan (if any), the most recent completion, and the most relevant in-progress item or blocker.
3. **If `pending-consolidation` is a non-empty array**, append a second line right after the summary: `⚠ <N> plan(s) archived with unconsolidated spec deltas — see pending-consolidation in STATUS.yaml`. This is a visibility signal, not a blocker — never refuse to proceed because of it.
4. If nothing was injected and no status file exists, ask the user for current project context before proceeding.

## ⚠️ Status Discipline — MANDATORY

Invoke the `update-status` skill (`/update-status`) **proactively**, without waiting to be asked, at every one of these:

- a completed task or logical group of changes;
- a `git commit`;
- a milestone, phase transition, or workflow handoff;
- a significant blocker;
- an explicit user signal: `"stop"`, `"checkpoint"`, `"save progress"`, `"end of session"`, `"that's it"`, `"talk to you tomorrow"`.

A `[status-freshness]` reminder in the conversation means unrecorded commits have already accumulated — act on it at the next natural break. Its **absence proves nothing**: that counter lives in the plugin process and does not survive a one-shot `opencode run`, so the triggers above hold whether or not the sidekick plugins are deployed here.

Do **not** defer to session-end. `STATUS.yaml` is the source of truth between sessions and must reflect reality at every checkpoint.

<!-- status-discipline-block:v3 END -->

## Project

Métra — privacy-first, local-first menstrual cycle tracker. Flutter app (Android + iOS), GPL-3.0, no backend, no telemetry. **Not** a fertility tracker; no gamification, no dark patterns. Non-negotiable invariants for any change: cloud providers only ever see encrypted blobs (zero-knowledge; key never leaves the device), all data local-first, WCAG 2.2 AA accessibility, no new dependencies without justification (`pubspec.yaml` is curated).

## Commands

- `make test` — `flutter test` (auto-runs `flutter pub get` only if `pubspec.yaml` is newer than the lockfile). `make test-full` = fresh `pub get` + full suite.
- Single test file (see the sqlite quirk below first): `flutter test test/domain/foo_test.dart`
- Codegen (Drift `.g.dart`, riverpod_generator) — required after editing `lib/data/database/**` or provider annotations:
  `dart run build_runner build --delete-conflicting-outputs`
- `dart format .` — CI fails on unformatted code. `flutter analyze` — strict (`strict-casts`, `strict-inference`, `strict-raw-types`, `require_trailing_commas`, `avoid_print`).
- `bash tools/check_license_headers.sh` — GPL-3.0 header must be on every hand-written `.dart` file in `lib/` and `test/` (generated `*.g.dart` / l10n excluded). Fix missing ones with `tools/add_license_header.sh`.

## CI — what a push to `main` must survive

`quality.yml` order: `flutter pub get --enforce-lockfile` → `build_runner build` → `dart format .` + `git diff --exit-code` (codegen must be deterministic and committed) → `flutter analyze` → license headers → `flutter test --coverage` → **80% line-coverage gate** (`*.g.dart` and `l10n` stripped before measuring).

- Flutter is pinned to **3.41.9** in every workflow. When upgrading locally, update the pins in `.github/workflows/*.yml` (and `tools/setup-environment.sh`), then commit the refreshed `pubspec.lock`.
- `test/ci/workflow_assertions_test.dart` asserts the exact text of the workflow YAML files — editing `.github/workflows/` can break `flutter test`. `test/ci/play_publish_workflow_test.dart` does the same for `android-play.yml` (manual-only, internal default, exact action pin).
- `ios-retry.yml` runs every 30 minutes and starts again (three times at most) the iOS runs that failed because GitHub had no macOS runner, on `main` and on pull requests; real build failures and `v*` tags are left alone. Rules: `tools/rerun-ios-without-runner.sh`, tested by `test/ci/ios_retry_test.dart`.
- `android-play.yml` publishes a signed AAB to a Play track. **Manual dispatch only** — never on push or tag (`v*` means iOS TestFlight). Requires `secrets.PLAY_SERVICE_ACCOUNT_JSON` in addition to the existing `KEYSTORE_*` set; it hard-fails without it rather than falling back to debug signing. `versionCode` is *not* bumped by CI — bump it in `android/app/build.gradle.kts` before each publish.
- `test/static/` contains grep-guard tests that scan `lib/features/backup/` and `lib/core/widgets/settings/` for forbidden patterns (token discipline, restore handling). Read them before touching those directories.

## Environment quirks

- Development happens inside a Linux distrobox — **no Mac, no iOS simulator**. iOS builds run only on the GitHub Actions macOS runner; to look at a screen on a hosted simulator use *Device preview* below; iOS verification is TestFlight on a physical device. Do not write code whose verification depends on a local iOS simulator.
- Drift/SQLCipher tests need a native `libsqlite3.so` the distrobox lacks. Workaround before running tests locally:
  `mkdir -p /tmp/sqlitelib && ln -sf /usr/lib/x86_64-linux-gnu/libsqlite3.so.0 /tmp/sqlitelib/libsqlite3.so` then `LD_LIBRARY_PATH=/tmp/sqlitelib flutter test`
- Development container (`container/`, image `ghcr.io/paolo-santucci/metra` built by `container.yml`, guide `CONTAINER.md`, common parts in the `container/common` submodule): Flutter, JDK 17, native sqlite libs (no `LD_LIBRARY_PATH` workaround needed), lcov, lefthook, `just`, user `dev` without sudo. The Android SDK is not in the image — `metra-bootstrap` installs it into `~/Android/Sdk` after the licences are accepted, and also sets up git/gh, caches, pub get, codegen and lefthook; `metra-smoke-test [--project|--full]` checks the environment. Agents run the app on the headless emulator in the container (`android-headless start | screenshot | stop`, needs a box created with `--kvm`); the windowed emulator for the user runs in the `android-dev-support` distrobox. When bumping Flutter, also bump `FLUTTER_VERSION`/`FLUTTER_SHA256` in `container/Containerfile` (`test/ci/container_test.dart` enforces it). OAuth keys for local builds: `container/dart-defines.json` (git-ignored). Container rules: see *Development container* below.
- Fresh machine bootstrap: `bash tools/setup-environment.sh` (Ubuntu 24.04/26.04 incl. Distrobox; installs Flutter 3.41.9, JDK 17, Android SDKs, native sqlite/SQLCipher libs; `--dry-run` available).
- Pre-commit: lefthook (`sudo dnf install lefthook && lefthook install` once per clone) formats staged `.dart` files in place.
- Backup-related builds need OAuth credentials via `--dart-define=DROPBOX_APP_KEY=... --dart-define=GOOGLE_OAUTH_CLIENT_ID=...` (CI injects them from secrets).
- Known flaky: `save_daily_log_test.dart` future-date rejection fails intermittently near Italian midnight UTC (timezone/DST boundary) — re-run before investigating.

## Architecture

Entry: `lib/main.dart` → `lib/app.dart` (MaterialApp, theme, go_router). Layers are strictly unidirectional, UI → Domain → Data:

- `lib/domain/` — pure business logic; never imports from `data/` or `features/`.
- `lib/data/` — `database/` (Drift + SQLCipher; **schemaVersion 11** in `app_database.dart`, migrations via `onUpgrade`), `repositories/`, `services/`.
- `lib/features/` — UI + Riverpod state. Never imports `data/database/` or `data/services/` directly — always through `repositories/`. Domain errors must not leak Drift/HTTP types.
- `lib/providers/` — Riverpod providers (`*Provider` suffix); `lib/l10n/` — localizations.

Cloud backup (`lib/data/services/backup/`) is multi-provider: Dropbox, Google Drive, iCloud — **one active provider at a time**; iCloud is iOS/iPadOS-only and must stay hidden on Android. OAuth is raw PKCE via `flutter_web_auth_2` (callback scheme `metra://oauth-callback`).

## Conventions that differ from defaults

- **Italian is the l10n template**: `lib/l10n/app_it.arb` is the template ARB (`l10n.yaml`), not English. Every user-facing string goes in both `app_it.arb` and `app_en.arb`.
- Commits: English, conventional format (`feat:`, `fix:`, `refactor:`, `docs:`, `test:`, `chore:`). Every commit leaves tests green — no half-finished implementations.
- If a UX detail isn't specified in the design docs, **ask, don't invent** — the design has a precise voice, and a wrong pattern is a regression, not an iteration.
- Read related repository/DAO/provider files before touching `data/` — layering means a change there can break `features/`.

## Versioning & release

Two independent version sources — updating `pubspec.yaml` alone does NOT bump Android:

- iOS: `pubspec.yaml` `version:` (currently `1.2.1+28`); the iOS build number is overridden by CI (`--build-number=$GITHUB_RUN_NUMBER` in `ios.yml`).
- Android: pinned in `android/app/build.gradle.kts` (`versionCode` must strictly increase per Play Store submission).

Tags `v*` trigger the TestFlight upload workflow; `android.yml` builds debug + release APK and signed AAB on every push to `main` (release falls back to debug signing when the keystore secret is absent, e.g. on forks).

Publishing to Play is a separate, human-triggered step: `android-play.yml` (`workflow_dispatch`, `track` = `internal` | `alpha` | `beta` | `production`, default `internal`) rebuilds the AAB, verifies it with `jarsigner`, and uploads it through the Play Developer API. CI never bumps `versionCode`; bump it in `android/app/build.gradle.kts` in its own commit first. Setup: `docs/guides/play-store-publishing.md`.

A final tag (`vX.Y.Z`, no `-rc`) also runs `android-release.yml`, which attaches signed APKs to a GitHub release. F-Droid compares them with its own build, so the build path, flags and Flutter pin must match its recipe: `docs/guides/fdroid-publishing.md`.

## Development container


The development environment is the image `ghcr.io/paolo-santucci/metra`
(`container/`, guide `CONTAINER.md`), built by the rules in
`container/common/RULES.md`. When you work inside it:

- Run `metra-bootstrap` once per container (idempotent; it never needs
  root) and `metra-smoke-test` when the environment seems broken. Use
  `--project` to include the checkout, `--full` for what CI runs.
- There is **no sudo**. Never try to obtain root, add packages at run time or
  disable SELinux; if a package or tool is missing, change
  `container/Containerfile` and say so.
- Never accept a licence on the user's behalf (`--accept-…` flags): ask.
- Never store tokens, keys or personal data in the repository, the image or
  logs.

When you change the container:

- Follow `container/common/RULES.md`: names, layout, required packages,
  what goes in the image and what in the bootstrap.
- **Never edit `container/common/`**: it is a submodule. Common changes go to
  `paolo-santucci/common-container`, then the submodule is updated.
- Keep `CONTAINER.md` in sync in the same commit (sections and tables listed
  in `RULES.md`, section 12) and `README.md`'s container section.
- Before committing: `shellcheck container/*.sh`, `bash -n` on every
  changed script, and parse `.github/workflows/container.yml` as YAML.
- The `Container image` workflow is the proof: an image change is done when
  it is green on the pull request. Report the run; do not claim checks you
  did not run.

Android apps: the user runs them on the windowed emulator of the
`android-dev-support` distrobox. Never run this repository's scripts or
builds in that box. You run the app yourself on the **headless emulator in
this container** (`CONTAINER.md`, "Physical device and emulator"):

```bash
android-headless start                 # boots metra-api36, prints emulator-5554
flutter run -d emulator-5554 --dart-define-from-file=container/dart-defines.json
android-headless screenshot /tmp/screen.png   # then look at the PNG
android-headless stop                  # when you are done
```

It needs `/dev/kvm`: if `android-headless start` reports none, say that the
box must be recreated with `--kvm`; do not try to work around it.

## Looking at the app on a device (Device preview)

Without `/dev/kvm` there is no emulator, and iOS builds need macOS. To see or
operate the app, use the `Device preview` workflow
(`.github/workflows/device-preview.yml`): GitHub-hosted runners build the app,
run one [Maestro](https://docs.maestro.dev) flow on the Android emulator and on
an iOS simulator, and return screenshots, the view hierarchy and logs. It is a
batch run, not a live session: write the whole interaction first, then read
what happened. Expect 15 to 30 minutes, so plan a flow that answers several
questions at once.

1. **Write the flow** as a `.yaml` file under `.maestro/`, starting from
   `.maestro/preview.yaml` (keep `appId: ${APP_ID}`). Select elements by
   visible text or accessible name; do not add test hooks to the app for it.
   Add `takeScreenshot: <name>` after every step you want to see. Commit and
   push it. A pull request that changes `.maestro/**`, `device-preview/**` or
   the workflow runs the default flow, `.maestro/preview.yaml`, by itself.
2. **Dispatch** any other flow on your branch (`target`: `both`, `android` or
   `ios`):

   ```sh
   gh api -X POST repos/paolo-santucci/metra/actions/workflows/device-preview.yml/dispatches \
     -f ref=<branch> -f 'inputs[target]=both' -f 'inputs[flow]=.maestro/<flow>.yaml'
   ```

3. **Find the run**, and check that `head_sha` is your commit. Look again
   after several minutes; do not poll in a loop.

   ```sh
   gh api 'repos/paolo-santucci/metra/actions/workflows/device-preview.yml/runs?branch=<branch>&per_page=1' \
     --jq '.workflow_runs[0] | [.id, .head_sha, .status, .conclusion] | @tsv'
   gh api repos/paolo-santucci/metra/actions/runs/<run-id>/jobs \
     --jq '.jobs[] | [.id, .name, .status, .conclusion] | @tsv'
   ```

4. **Extract the screenshots** from the job log, then open and look at them:

   ```sh
   gh api repos/paolo-santucci/metra/actions/jobs/<job-id>/logs > job.log
   awk '/^[^ ]+ -----BEGIN DEVICE PREVIEW PNG/ { name = $0; sub(/^.*PNG (android|ios) /, "", name); sub(/-----$/, "", name)
          gsub(/\//, "_", name); out = name ".b64"; next }
        /^[^ ]+ -----END DEVICE PREVIEW PNG/ { close(out); out = ""; next }
        out != "" { sub(/^[^ ]+ /, ""); print > out }' job.log
   for f in *.b64; do openssl base64 -d -in "$f" -out "${f%.b64}"; done
   ```

   The step "Print the accessible text of the last screen" lists the names a
   flow can select. The artifacts `device-preview-android` and
   `device-preview-ios` hold everything.
5. **Report what you saw**, with the run URL and the commit. A failed,
   cancelled or timed-out run is not a look at the app, and a hosted emulator
   or simulator is not a physical device.

The common parts live in
[`paolo-santucci/common-device-preview`](https://github.com/paolo-santucci/common-device-preview):
change them there, then update the commit pinned in the workflow.

## Docs map

`docs/` is the internal doc root **and** the public Jekyll site (GitHub Pages). Key locations:

- `docs/canon/spec/INDEX.md` — canonical app spec, one slice per domain (backup, calendar, encryption, …). Consult before writing any text describing current product behavior.
- `docs/canon/product-vision.md`, `product-narrative.md`, `ui-design-bible.md` — vision, voice, UI source of truth.
- `docs/plans/` + `docs/specs/` (with `archive/`) — sprint plans and specs; workflow state lives in `STATUS.yaml`.
- `docs/it/help/` + `docs/en/help/` — **user-facing** help pages. They drift when features ship without a doc update (has happened repeatedly); when auditing them, diff against the canon spec and the code, never trust the existing prose.
- `docs/guides/cloud-provider-setup.md` — provider credential provisioning (not on the public site). `docs/guides/play-store-publishing.md` — Play service account, secret setup, track dispatch (not on the public site).

