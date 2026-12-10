<!-- ======================================================================
     INTERNAL DEVELOPER GUIDE — NOT FOR PUBLICATION
     docs/guides/ is excluded from the GitHub Pages build.
     ====================================================================== -->

# Dev Container — Developer Guide

**Audience:** anyone developing Métra on Linux (or on macOS/Windows for Android-only work).

**Purpose:** get a working Métra toolchain in minutes, identical to CI, without installing Flutter, a JDK or native libraries on the host.

**Files:** `.devcontainer/` · **Image workflow:** `.github/workflows/devcontainer.yml` · **Guard tests:** `test/ci/devcontainer_test.dart`

---

## 1. What you get

The image `ghcr.io/paolo-santucci/metra-devcontainer` is built by GitHub Actions from `.devcontainer/Dockerfile` and published to the GitHub Container Registry (GHCR).

| Shipped in the image | Version / note |
| --- | --- |
| Ubuntu 24.04 (`mcr.microsoft.com/devcontainers/base`) | user `vscode`, `sudo`, git, zsh |
| Flutter SDK + Dart | **3.41.9**, same pin as every CI workflow, checksum-verified |
| Flutter Android engine artifacts | `flutter precache --android` |
| Warm pub cache | every package in `pubspec.lock`, so `flutter pub get` works offline |
| OpenJDK 17 | what `android/app/build.gradle.kts` targets |
| `libsqlite3-dev`, `libsqlcipher-dev`, `sqlite3` | Drift tests run with no `LD_LIBRARY_PATH` workaround |
| `lcov` | the CI coverage gate (`quality.yml`) |
| `lefthook` | pre-commit `dart format` (`lefthook.yml`) |
| `python3` + Pillow | `tools/compose-help-screenshot.py` |
| `shellcheck`, `jq` | script hygiene |
| Emulator runtime libraries | so the emulator can start once installed |
| VS Code: Dart + Flutter extensions | configured on `/home/vscode/flutter` |

Flutter and Dart analytics are **off** in the image (Métra is a no-telemetry project).

| **Not** in the image | Why | Who installs it |
| --- | --- | --- |
| Android SDK (cmdline-tools, platform-tools, platform 36, build-tools, NDK) | The Android SDK License Agreement forbids redistribution and must be accepted by each user | `bash .devcontainer/bootstrap.sh` |
| Android emulator + system image | Same licence; also needs KVM from the host | `bash .devcontainer/bootstrap.sh --with-emulator` |
| OAuth keys (`DROPBOX_APP_KEY`, `GOOGLE_OAUTH_CLIENT_ID`) | Secrets | You, in `.devcontainer/dart-defines.json` (git-ignored) |
| Xcode / iOS toolchain | Linux container | Not possible — iOS builds stay on the macOS GitHub runner (`ios.yml`) |
| Release keystore, Play service account | Secrets | CI only (`android.yml`, `android-play.yml`) |

The Android SDK and the Gradle cache live in two **named Docker volumes** (`metra-android-sdk`, `metra-gradle`), so they survive container rebuilds and image updates: you install the SDK once per machine, not once per container.

---

## 2. Prerequisites

- A container engine: **Docker** (Docker Engine or Docker Desktop) or **Podman** (see §7).
- One of:
  - **VS Code** with the *Dev Containers* extension (`ms-vscode-remote.remote-containers`), or
  - the **Dev Container CLI**: `npm install -g @devcontainers/cli`, or
  - **GitHub Codespaces** (works as is: the image is public once §8 is done).
- ~15 GB free disk (image ~4 GB, Android SDK ~5 GB, Gradle cache ~2 GB, emulator +8 GB).
- x86-64 host. The image is `linux/amd64` only: Flutter and the Android SDK have no official Linux arm64 builds. On Apple Silicon it runs under emulation (slow; Android builds only).

---

## 3. First start

### VS Code

1. Clone the repo and open it in VS Code.
2. *Command Palette* → **Dev Containers: Reopen in Container**.
3. Pick **Métra (prebuilt image)**. (Pick **Métra (local build)** only if you are changing the `Dockerfile` or cannot reach GHCR — it builds the same image on your machine.)
4. Wait for the post-create step: it runs `bash .devcontainer/bootstrap.sh --project-only`, i.e. `flutter pub get`, `build_runner` codegen, `lefthook install`, and creates `.devcontainer/dart-defines.json` from the example.

### Dev Container CLI

```bash
devcontainer up --workspace-folder .
devcontainer exec --workspace-folder . bash
```

For the local-build variant add `--config .devcontainer/local-build/devcontainer.json`.

### Install the Android SDK (once per machine)

In a terminal **inside the container**:

```bash
bash .devcontainer/bootstrap.sh --android-only
```

The script downloads the command-line tools from `dl.google.com`, shows the Android SDK licences (answer `y` to each one after reading it), and installs:

- `platform-tools` (adb)
- `platforms;android-36` and `ndk;28.2.13676358` — both read from the Flutter SDK (`FlutterExtension.kt`), so they follow the Flutter pin automatically
- `build-tools;35.0.0` — the default of AGP 8.11 (`android/settings.gradle.kts`)

Anything else Gradle needs is downloaded on the first build, since the licences are now accepted.

Non-interactive (scripts, Codespaces prebuilds) — only if you have read and accept the licences at <https://developer.android.com/studio/terms>:

```bash
bash .devcontainer/bootstrap.sh --android-only --accept-android-licenses
```

Then check:

```bash
flutter doctor -v
```

Expected: Flutter ✓, Android toolchain ✓. "Chrome", "Linux toolchain" and "Xcode" are disabled or missing on purpose.

### `bootstrap.sh` reference

| Option | Effect |
| --- | --- |
| *(none)* | Android SDK + project setup |
| `--project-only` | pub get, codegen, git hook, `dart-defines.json` (what post-create runs) |
| `--android-only` | Android SDK only |
| `--accept-android-licenses` | accept licences without prompting |
| `--with-emulator` | also emulator + `metra-api36` AVD via `tools/install-android-emulator.sh` |
| `--dry-run` | print the commands, change nothing |

Overrides via environment: `ANDROID_HOME`, `CMDLINE_TOOLS_BUILD` (default `13114758`), `CMDLINE_TOOLS_SHA256` (verify the zip), `BUILD_TOOLS`.

Every step is idempotent: re-run the script any time (e.g. after a Flutter upgrade that raises `compileSdk` or the NDK).

---

## 4. Daily work

Everything in `AGENTS.md` → *Commands* works unchanged, and the CI sequence can be reproduced exactly:

```bash
make test                                   # flutter test
dart run build_runner build --delete-conflicting-outputs
dart format .
flutter analyze
bash tools/check_license_headers.sh
flutter test --coverage --no-pub            # then the lcov gate from quality.yml
```

The `libsqlite3.so` workaround from *Environment quirks* is **not** needed in the container.

### Builds that need the OAuth keys

Cloud backup needs the Dropbox / Google keys at build time. Put them in `.devcontainer/dart-defines.json` (git-ignored; template in `dart-defines.example.json`; provisioning in `docs/guides/cloud-provider-setup.md`) and pass the file:

```bash
flutter build apk --debug --dart-define-from-file=.devcontainer/dart-defines.json
flutter run           --dart-define-from-file=.devcontainer/dart-defines.json
```

Leave the values empty if you do not work on backup: the app builds and runs, only the provider connection fails.

---

## 5. Running on a physical Android device

The container does not see the host's USB bus by default. Two options:

**A. Wireless debugging (recommended, no extra privileges).** On the phone: *Developer options → Wireless debugging → Pair device with pairing code*. Then in the container:

```bash
adb pair <phone-ip>:<pairing-port>     # enter the 6-digit code
adb connect <phone-ip>:<debug-port>
flutter devices
flutter run --dart-define-from-file=.devcontainer/dart-defines.json
```

Phone and host must be on the same network; the container reaches it through the host's NAT.

**B. USB (Linux hosts).** In `.devcontainer/devcontainer.json` set:

```jsonc
"runArgs": ["--privileged", "-v", "/dev/bus/usb:/dev/bus/usb"],
```

then *Dev Containers: Rebuild Container*. Stop any `adb` server on the host first (`adb kill-server`), otherwise it holds the device.

---

## 6. Android emulator (optional, Linux hosts with KVM)

1. Check the host has KVM: `ls -l /dev/kvm`.
2. In `devcontainer.json` set `"runArgs": ["--device=/dev/kvm"]` and rebuild the container.
3. Install it: `bash .devcontainer/bootstrap.sh --android-only --with-emulator`.
4. Start it headless and connect Flutter:

   ```bash
   emulator -avd metra-api36 -no-window -no-audio -gpu swiftshader_indirect &
   adb wait-for-device
   flutter run --dart-define-from-file=.devcontainer/dart-defines.json
   ```

There is no display inside the container: use the emulator for `flutter test integration_test`, `adb exec-out screencap` screenshots (see `tools/install-android-emulator.sh` output) or `scrcpy` from the host. For interactive UI work a physical device (§5) is faster.

---

## 7. Podman (Fedora / distrobox users)

The configuration also works with Podman. In VS Code set `"dev.containers.dockerPath": "podman"`. For rootless Podman add to `runArgs`:

```jsonc
"runArgs": ["--userns=keep-id"],
```

so files you create in the workspace keep your host UID. The image user `vscode` has UID 1000; if your host UID differs, `updateRemoteUserUID` remaps it at container creation (all SDKs live under `/home/vscode`, which is remapped with it).

Do **not** run the dev container from inside a distrobox: use the host's Podman directly.

---

## 8. How the image is built and published

`.github/workflows/devcontainer.yml`:

| Trigger | What happens |
| --- | --- |
| Push to `main` touching `.devcontainer/**`, `pubspec.yaml`, `pubspec.lock` or the workflow | build → smoke test → push |
| Pull request touching `.devcontainer/**` or the workflow | build → smoke test, **no push** |
| Monthly schedule (day 3, 04:17 UTC) | rebuild to pick up base-image security fixes |
| Manual (`workflow_dispatch`) | build → smoke test → push |

Tags pushed to `ghcr.io/paolo-santucci/metra-devcontainer`:

- `latest` — what `devcontainer.json` uses
- `flutter-3.41.9` — pin it in `devcontainer.json` if you need a frozen toolchain
- `sha-<short>` — exact commit, for bisecting

The smoke test checks Flutter, Java, lefthook, the sqlite library, an **offline** `flutter pub get --enforce-lockfile` against the warm cache, and a `bootstrap.sh --dry-run`.

Authentication uses the workflow's `GITHUB_TOKEN` (`packages: write`); no secret to configure.

### One-time setup after the first publish

GHCR creates new packages as **private**. To let VS Code, Codespaces and contributors pull without logging in:

1. GitHub → your profile → *Packages* → `metra-devcontainer` → *Package settings*.
2. *Danger zone* → **Change visibility → Public**.
3. Check that *Manage Actions access* lists `paolo-santucci/metra` with **Write** (normally automatic, via the `org.opencontainers.image.source` label).

If you keep it private, every user must log in first: `echo <PAT with read:packages> | docker login ghcr.io -u <user> --password-stdin`.

### Pulling an update

```bash
docker pull ghcr.io/paolo-santucci/metra-devcontainer:latest
```

then *Dev Containers: Rebuild Container*. The Android SDK and Gradle volumes are kept.

---

## 9. Maintenance

**Flutter upgrade.** Along with the workflow pins listed in `AGENTS.md`, update in `.devcontainer/Dockerfile`:

- `ARG FLUTTER_VERSION=...`
- `ARG FLUTTER_SHA256=...` — from `https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json` (`sha256` of the matching `archive`)

`test/ci/devcontainer_test.dart` fails if `FLUTTER_VERSION` and `quality.yml` disagree. Then re-run `bash .devcontainer/bootstrap.sh --android-only` inside the new container to pull a newer platform/NDK if Flutter raised them.

**lefthook upgrade.** Bump `LEFTHOOK_VERSION` and `LEFTHOOK_SHA256` (SHA-256 of `https://registry.npmjs.org/lefthook-linux-x64/-/lefthook-linux-x64-<version>.tgz`).

**Android command-line tools.** Bump `CMDLINE_TOOLS_BUILD` in `bootstrap.sh`.

**New file copied into the image.** The build context is the repo root filtered by `.devcontainer/Dockerfile.dockerignore` (an allowlist): add a `!path` line for it, or `COPY` fails.

**New system package.** Add it to the `apt-get install` list in the `Dockerfile` with a one-line reason in the comment above it; mention it in §1.

---

## 10. Troubleshooting

| Symptom | Fix |
| --- | --- |
| `Android SDK not installed yet` banner in every terminal | Run `bash .devcontainer/bootstrap.sh --android-only`. |
| `no terminal to show the Android SDK licences` | You ran the script non-interactively: use a terminal, or `--accept-android-licenses`. |
| `denied` / `unauthorized` pulling the image | The GHCR package is still private (§8), or log in to `ghcr.io`. |
| Gradle `licences not accepted` for a new package | `sdkmanager --licenses`, then rebuild. |
| Start over with a clean SDK | Close VS Code, then `docker volume rm metra-android-sdk metra-gradle`. |
| `Permission denied` writing to the workspace (Podman) | Add `--userns=keep-id` (§7). |
| `flutter` missing in a login shell | `/etc/profile.d/10-metra-sdk.sh` restores `PATH`; open a new terminal. |
