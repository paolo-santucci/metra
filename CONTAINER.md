# Development container

One image has everything that may be redistributed to develop, test and run
Métra on Linux: Flutter and Dart at the CI pin, JDK 17, the native sqlite and
SQLCipher libraries the tests load, lcov, lefthook, the emulator's runtime and
the command-line tools. The Android SDK cannot ship in an image (its licence
forbids redistribution), so a bootstrap script installs it into your home
after you accept its licences. The same script sets up your personal state
(git identity, GitHub login, Flutter settings, caches, the OAuth keys file),
which also lives in your home or your checkout, not in the image.

The image is published as **`ghcr.io/paolo-santucci/metra`** and built from
[`container/Containerfile`](container/Containerfile). iOS builds still need
macOS and Xcode: they run on the macOS runner (`ios.yml`).

- [What is in the image](#what-is-in-the-image)
- [Get the image](#get-the-image)
- [Use it with airtight-box](#use-it-with-airtight-box) (recommended for agents)
- [Use it with Podman](#use-it-with-podman)
- [Use it with Docker](#use-it-with-docker)
- [Bootstrap](#bootstrap)
- [Smoke tests](#smoke-tests)
- [Daily work](#daily-work)
- [Physical device and emulator](#physical-device-and-emulator)
- [Build the image locally](#build-the-image-locally)
- [How CI builds and publishes the image](#how-ci-builds-and-publishes-the-image)
- [Upgrading Flutter](#upgrading-flutter)
- [What the image does not contain](#what-the-image-does-not-contain)
- [Troubleshooting](#troubleshooting)
- [Changes from the old dev container](#changes-from-the-old-dev-container)

## What is in the image

| Component | Details |
| --- | --- |
| Base | Ubuntu 24.04, `linux/amd64` only (Flutter and the Android SDK have no Linux arm64 builds) |
| Flutter | **3.41.9**, the pin of every CI workflow, checksum-verified, in `/opt/flutter`, with the Android engine artifacts precached. Analytics off; web, Linux, macOS and Windows targets off |
| Java | OpenJDK 17 (`JAVA_HOME`), what `android/app/build.gradle.kts` targets |
| Test libraries | `libsqlite3-dev` (the unversioned `libsqlite3.so` the Drift tests open, so no `LD_LIBRARY_PATH` workaround), `sqlite3`, `libsqlcipher-dev`, `lcov` (the coverage gate) |
| Tools | `git`, `git-filter-repo`, `gh` (from GitHub's apt repository), `vim`, `ripgrep` (`rg`), `lefthook` (the pre-commit formatter, checksum-verified), `shellcheck`, `jq`, `python3` with Pillow (`tools/compose-help-screenshot.py`), `curl`, `zip`/`unzip`, `openssh-client`, `bash-completion` |
| Android SDK | **Not in the image.** `metra-bootstrap` installs it into `~/Android/Sdk` once you accept the licences |
| Emulator | Its runtime libraries, Mesa for `-gpu host`, `scrcpy`, `Xwayland`, `wayland-info`. The emulator itself is an SDK package: `metra-bootstrap --with-emulator` installs it |
| Seeds | The pub cache for `pubspec.lock` (`/opt/pub-cache-seed`) and the Gradle distribution `android/gradle/wrapper` pins (`/opt/gradle-seed`). The bootstrap copies them into `~/.pub-cache` and `~/.gradle` |
| User | `dev`, uid/gid 1000, **no sudo** |
| Helpers | `metra-bootstrap`, `metra-smoke-test` |

Environment: `JAVA_HOME`, `FLUTTER_ROOT`, `METRA_FLUTTER_VERSION`,
`FLUTTER_SUPPRESS_ANALYTICS` and `DART_SUPPRESS_ANALYTICS` are set in the image,
and `PATH` has Flutter and Dart. `/etc/profile.d/10-metra.sh`, read by login
shells and by interactive bash, adds `ANDROID_HOME` and `ANDROID_SDK_ROOT`
(`~/Android/Sdk`, the Android Studio default) and puts `~/.pub-cache/bin` and
the SDK's `cmdline-tools`, `platform-tools` and `emulator` directories on
`PATH`. Shells that do not inherit the image environment (`su -`, SSH, some
terminal integrations) get the other values from the same file.

## Get the image

```bash
podman pull ghcr.io/paolo-santucci/metra:latest
```

Tags: `latest` (default branch), `flutter-<version>` (the Flutter pin, to
freeze a toolchain), `sha-<commit>` (every published build) and `YYYYMMDD`
(weekly rebuild). If the pull is denied, the GHCR package is still private:
make it public in the package settings, or `podman login ghcr.io` with a token
that can read packages. To build the image yourself, see
[Build the image locally](#build-the-image-locally).

## Use it with airtight-box

[airtight-box](https://github.com/paolo-santucci/airtight-box) runs the image
as a persistent rootless Podman container with its own home, no access to
your real home, and SELinux enforcing. It is the recommended way to let coding
agents work on Métra.

```bash
airtight-box metra --image ghcr.io/paolo-santucci/metra:latest \
    --home-mode shared --gpu auto --gui wayland --kvm \
    --pids 4096 --memory 12g

airtight-box --enter metra
metra-bootstrap --clone          # clone into ~/metra, install the SDK, set up
cd ~/metra
make test
```

- **Home:** `/home/metra` inside the container, `~/podman-home/metra` on the
  host. With `--home-mode shared` you can open the checkout from the host as
  your own files. The image's `dev` account becomes your login name.
- **GUI:** `--gui wayland` lets scrcpy open windows on your desktop. It needs
  the airtight-box SELinux domain, installed once (see the airtight-box
  README). Without it, use `--gui none`.
- **KVM:** `--kvm` passes `/dev/kvm` for the emulator. Leave it out if you
  only build and test, or use a phone (see
  [Physical device and emulator](#physical-device-and-emulator)).
- **Resources:** Gradle, the Dart analyzer and the emulator need more than the
  airtight-box defaults; `--pids` also counts threads.
- **Root:** there is no sudo. Run administrative commands from the host with
  `airtight-box --root-run metra COMMAND` (create the box with `--packages`
  if you need `apt-get`).
- **Updating the image:** pull the new image, remove the container and create
  it again with the same command. The home is kept (SDK, caches, settings);
  run `metra-bootstrap` again, it only changes what is missing.

## Use it with Podman

Rootless Podman, with your checkout on the host mounted into the container:

```bash
cd ~/src/metra                           # your checkout on the host
podman run -d --name metra \
    --userns=keep-id:uid=1000,gid=1000 \
    -v "$PWD":/workspace:Z \
    -v metra-home:/home/dev \
    --memory 12g --pids-limit 4096 \
    ghcr.io/paolo-santucci/metra:latest sleep infinity

podman exec -it metra bash -l
metra-bootstrap
```

What each option does:

| Option | Why |
| --- | --- |
| `--userns=keep-id:uid=1000,gid=1000` | Maps your host user onto `dev`, whatever your host uid, so the checkout is writable and new files belong to you |
| `-v "$PWD":/workspace:Z` | The checkout. `:Z` gives it a private SELinux label for this container, so SELinux stays on (do not use `--security-opt label=disable`). Use `:Z` only on your own project directories, never on your home |
| `-v metra-home:/home/dev` | A named volume for the home: the Android SDK, the pub and Gradle caches, git configuration, GitHub login, Flutter settings and AVDs survive a new container |
| `--memory`, `--pids-limit` | Gradle and the analyzer need room; the pids limit counts threads |

For the emulator add `--device /dev/kvm --group-add keep-groups` (on Fedora
`/dev/kvm` is mode 0666; elsewhere your user must be in the `kvm` group, which
`keep-groups` carries into the container) and `--device /dev/dri` for GPU
rendering.

For a one-off shell instead of a long-running container:

```bash
podman run -it --rm --userns=keep-id:uid=1000,gid=1000 \
    -v "$PWD":/workspace:Z -v metra-home:/home/dev \
    ghcr.io/paolo-santucci/metra:latest
```

A handy alias for `~/.bashrc`:

```bash
alias metra-shell='podman run -it --rm --userns=keep-id:uid=1000,gid=1000 -v "$PWD":/workspace:Z -v metra-home:/home/dev ghcr.io/paolo-santucci/metra:latest'
```

Notes:

- Root commands: `podman exec --user root metra apt-get install -y PACKAGE`.
  Changes made this way stay in that container only; add lasting packages to
  the Containerfile.
- Run Podman on the host, not inside a distrobox.
- Rootful Podman (`sudo podman`) does not support `keep-id`; use rootless.
- If rootless networking fails with `/dev/net/tun: Permission denied` (some
  locked-down hosts), add `--network=host`.
- **Windows on your desktop (scrcpy):** with plain Podman, SELinux does not
  let a container connect to your session's Wayland socket, and turning
  SELinux off for the container is not worth it. Run the emulator headless and
  use `adb`, or use airtight-box with `--gui wayland`.
- The lefthook hook calls `lefthook`, which is in the container: commit from
  inside it. Committing from the host prints `Can't find lefthook in PATH` and
  continues without formatting.

## Use it with Docker

The image works with Docker as well, on Linux:

```bash
docker run -it --rm -v "$PWD":/workspace -v metra-home:/home/dev \
    ghcr.io/paolo-santucci/metra:latest
```

The development user is uid 1000: the checkout must be writable by uid 1000
(or pass `--user "$(id -u):$(id -g)"`; Flutter itself stays usable because
`/etc/gitconfig` marks `/opt/flutter` safe). For the emulator add `--device
/dev/kvm --group-add "$(getent group kvm | cut -d: -f3)"`. Docker Desktop on
macOS and Windows has no `/dev/kvm`; on Apple Silicon the amd64 image runs
under emulation, slowly.

## Bootstrap

`metra-bootstrap` sets up what an image cannot carry, because it is personal,
needs your consent or belongs to one checkout. It never needs root and every
step checks before it changes anything, so you can run it again at any time,
for example after a Flutter upgrade that raises the platform or the NDK.

| Step | What it does |
| --- | --- |
| git identity | Asks for `user.name` and `user.email` if they are missing; sets `init.defaultBranch=main` and `core.editor=vim` only when unset |
| GitHub CLI | Uses `GH_TOKEN`/`GITHUB_TOKEN` if set, otherwise runs `gh auth login` and `gh auth setup-git` |
| Checkout | Finds the checkout (current directory, `/workspace`, `~/metra`) or clones it with `--clone[=DIR]` |
| safe.directory | Marks the checkout safe only if git refuses it (owned by another uid) |
| Flutter settings | Analytics off, Android-only targets, `--jdk-dir`: Flutter keeps these in your home, so they are set per user |
| Android SDK | Downloads the command-line tools into `~/Android/Sdk`, shows you the licences (`sdkmanager --licenses`), then installs `platform-tools`, `platforms;android-36` and `ndk;28.2.13676358` (read from the Flutter SDK, so they follow the Flutter pin) and `build-tools;35.0.0` (the default of AGP 8.11). Without a terminal it needs `--accept-android-licenses`. With `--with-emulator` it also runs `tools/install-android-emulator.sh`: the emulator, an API 36 system image and the `metra-api36` AVD |
| Caches | Copies the image's pub cache and Gradle distribution into `~/.pub-cache` and `~/.gradle` |
| Project | `flutter pub get --enforce-lockfile`, `build_runner` code generation, `lefthook install`, and `container/dart-defines.json` from the example (git-ignored) |
| Host devices | Reports whether `/dev/kvm` is usable (`emulator -accel-check` once the emulator is installed), a GPU render node and a Wayland display |
| Smoke test | Runs `metra-smoke-test` at the level you choose |

```text
metra-bootstrap [options]
  --non-interactive    never prompt; steps that need input are reported instead
  --interactive        prompt even when stdin does not look like a terminal
  --repo DIR           the checkout
  --clone[=DIR]        clone the repository into DIR (default ~/metra)
  --accept-android-licenses
                       accept the Android SDK licences without showing them
                       (only once you have read and agree to them:
                       https://developer.android.com/studio/terms)
  --with-emulator      also install the emulator, a system image and the
                       metra-api36 AVD (about 8 GB)
  --skip-android-sdk   do not install or update the Android SDK
  --skip-project-setup do not run pub get, code generation and lefthook install
  --skip-smoke-test    do not run the smoke test at the end
  --smoke-level LEVEL  image | project | full  (default: image)
```

Environment overrides: `ANDROID_HOME`, `ANDROID_CMDLINE_TOOLS_VERSION`
(default `13114758`), `ANDROID_CMDLINE_TOOLS_SHA256` (verify the zip),
`ANDROID_BUILD_TOOLS`, `METRA_REPO_URL`.

It ends with a summary of what is still to do by hand and exits with status 1
if anything failed.

## Smoke tests

`metra-smoke-test` checks that the environment is healthy. It runs every check
and reports all problems at once; warnings do not fail the run.

| Level | Checks |
| --- | --- |
| *(default)* image | Non-root user, writable home, image environment, UTF-8 locale. `git`, `gh`, `git-filter-repo`, `vim`, `rg`, `curl`, `zip`/`unzip`, `jq`, `shellcheck`, `python3`, `sqlite3`, `lcov`, `lefthook`, each one found and the main ones exercised (commit, history rewrite, search, headless edit, lint). JDK 17 compiles and runs a class. Flutter is the version the image was built for, Dart runs a program, the Android engine artifacts are precached, analytics are suppressed. `libsqlite3.so` and `libsqlcipher.so` load by name, `sqlite3` runs a query, Pillow imports. The Android SDK in `~/Android/Sdk`, if installed (a warning if not): licence, packages, `adb`, `aapt2`, the emulator if installed. `scrcpy` runs, `Xwayland` is installed. Host devices: `/dev/kvm`, GPU render node, Wayland display (missing devices are warnings). The pub and Gradle seeds, and their copies in your home |
| `--project` | Also: the Android SDK is required; the checkout is readable by git and writable; its Flutter pin (`quality.yml`) matches the image; `container/dart-defines.json` is git-ignored; the lefthook hook is installed; `flutter pub get` resolves the lockfile; `flutter test test/ci` (the CI and container guards) passes; `flutter build apk --debug` produces the APK |
| `--full` | Also what `quality.yml` runs: `build_runner build`, `dart format` (no changes), `flutter analyze`, `tools/check_license_headers.sh`, the whole `flutter test` suite |
| `--emulator` | With any level: boots the `metra-api36` AVD headless, installs the debug APK, starts the app and checks it is running, then stops the emulator. Needs `/dev/kvm` and `metra-bootstrap --with-emulator` |

```bash
metra-smoke-test                       # the image, in seconds, offline
metra-smoke-test --project             # plus the guard tests and a debug APK
metra-smoke-test --full --emulator     # everything
```

## Daily work

Everything in `AGENTS.md` → *Commands* works unchanged, and the CI sequence
can be reproduced exactly:

```bash
make test
dart run build_runner build --delete-conflicting-outputs
dart format .
flutter analyze
bash tools/check_license_headers.sh
flutter test --coverage --no-pub
```

The `libsqlite3.so` workaround from *Environment quirks* is **not** needed in
the container. `metra-smoke-test --full` runs the same sequence without
reformatting anything.

**Builds that need the OAuth keys.** Cloud backup needs the Dropbox and Google
keys at build time. Put them in `container/dart-defines.json` (git-ignored,
created by the bootstrap from `container/dart-defines.example.json`;
provisioning in `docs/guides/cloud-provider-setup.md`) and pass the file:

```bash
flutter build apk --debug --dart-define-from-file=container/dart-defines.json
flutter run           --dart-define-from-file=container/dart-defines.json
```

Leave the values empty if you do not work on backup: the app builds and runs,
only connecting a provider fails.

## Physical device and emulator

**A phone over wireless debugging** works with every engine, no device needs
to be passed in. On the phone: *Developer options → Wireless debugging → Pair
device with pairing code*. Then, in the container:

```bash
adb pair <phone-ip>:<pairing-port>     # enter the 6-digit code
adb connect <phone-ip>:<debug-port>
flutter devices
flutter run --dart-define-from-file=container/dart-defines.json
```

Phone and host must be on the same network. USB devices do not carry over
well into a rootless user namespace: prefer wireless debugging.

**The emulator** needs a Linux host with hardware virtualisation and
`/dev/kvm` passed in (airtight-box `--kvm`, Podman `--device /dev/kvm
--group-add keep-groups`). Install it once; it stays in your home:

```bash
metra-bootstrap --with-emulator
emulator -avd metra-api36 -no-window -no-audio -gpu swiftshader_indirect &
adb wait-for-device
flutter run --dart-define-from-file=container/dart-defines.json
```

- **GPU:** with a render node in `/dev/dri` (airtight-box `--gpu`, Podman
  `--device /dev/dri`) use `-gpu host` instead of `swiftshader_indirect`.
- **Seeing the screen:** with a Wayland display (airtight-box `--gui
  wayland`), `scrcpy` mirrors the emulator or a phone in a window. Without
  one, use `adb exec-out screencap -p > screen.png`, which is also how the
  help screenshots are captured.
- **Other system images and AVDs:** `bash tools/install-android-emulator.sh
  --help`. Everything lands in your home.
- **Resources:** an emulator that dies during boot often hit the container's
  memory or pids limit.

## Build the image locally

The build context is the repository root:

```bash
podman build -f container/Containerfile -t metra .
```

Then use `localhost/metra` instead of `ghcr.io/paolo-santucci/metra:latest` in
the commands above. Build arguments:

| Argument | Default |
| --- | --- |
| `FLUTTER_VERSION` / `FLUTTER_SHA256` | `3.41.9` and its checksum (keep in step with the workflow pins) |
| `LEFTHOOK_VERSION` / `LEFTHOOK_SHA256` | `2.3.2` and its checksum |
| `USERNAME`, `USER_UID`, `USER_GID` | `dev`, `1000`, `1000` |

Only `pubspec.yaml`, `pubspec.lock`, `android/gradle/wrapper/gradle-wrapper.properties`
and the three scripts in `container/` are sent to the build (`.dockerignore`,
which Podman reads too).

## How CI builds and publishes the image

`.github/workflows/container.yml`:

| Trigger | Builds and tests | Publishes |
| --- | --- | --- |
| Push to `main` touching `container/**`, `.dockerignore`, the workflow, `pubspec.yaml`, `pubspec.lock` or `android/gradle/wrapper/**` | yes | `latest`, `flutter-<version>`, `sha-<commit>` |
| Pull request to `main` touching the same paths | yes | no |
| Weekly schedule (Monday 04:17 UTC): Ubuntu security fixes, new `gh` and JDK patch releases | yes | `latest`, `flutter-<version>`, `sha-<commit>`, `YYYYMMDD` |
| Manual run (**Actions → Container image → Run workflow**) | yes | when run on `main` |

Every run lints the scripts in `container/` with shellcheck, executes the
image smoke test, then the bootstrap and the `--project` smoke test against the
checkout. The bootstrap installs the Android SDK inside the throwaway test
container, accepting the licences for that run as the Android workflows do;
nothing of it reaches the published image. A manual run can also tick
*full_check* (what `quality.yml` runs) and *emulator_check* (boots the
emulator on the runner's KVM and starts the app). Nothing is published unless
every step passes.

`test/ci/container_test.dart`, part of `flutter test`, guards the setup: the
image's Flutter pin matches `quality.yml`, the required tools are installed,
the Android SDK and sudo stay out of the image, pull requests never publish,
and `container/dart-defines.json` is git-ignored.

## Upgrading Flutter

1. Bump `flutter-version` in every workflow (`quality.yml`, `android.yml`,
   `android-play.yml`, `ios.yml`).
2. Bump `FLUTTER_VERSION` and `FLUTTER_SHA256` in `container/Containerfile`.
   The checksum is in Flutter's release list:
   `https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json`
   (`sha256` of the `stable` archive for that version).
3. Commit the refreshed `pubspec.lock`. The pull request builds and tests the
   image; merging publishes `latest` and `flutter-<version>`.
4. In your container: pull, recreate, run `metra-bootstrap` (it installs the
   platform or NDK the new Flutter asks for).

## What the image does not contain

- **The Android SDK and the emulator:** their licence forbids redistribution;
  `metra-bootstrap` installs them into your home.
- **The iOS toolchain:** it needs macOS and Xcode; iOS builds run on the macOS
  runner and are verified on TestFlight.
- **Secrets:** the release keystore, the Play service account and the real
  OAuth keys exist only as CI secrets (or in your git-ignored
  `container/dart-defines.json`).
- **Anything personal:** git identity, GitHub login, settings and caches are
  created in your home by the bootstrap.
- **sudo:** the development user cannot become root. Root work goes through
  the host (`podman exec --user root`, `airtight-box --root-run`), so an agent
  working as the development user cannot either.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `denied` / `unauthorized` pulling the image | The GHCR package is still private: make it public, or `podman login ghcr.io` |
| `Permission denied` on `/workspace` | Rootless Podman: use `--userns=keep-id:uid=1000,gid=1000` and mount with `:Z` |
| Workspace files owned by a high uid such as `100999` on the host | `keep-id` is missing from the `podman run` command |
| `git` refuses the checkout (`dubious ownership`) | Run `metra-bootstrap` (marks it safe) |
| `the Android SDK is not installed` | Run `metra-bootstrap` in a terminal and accept the licences |
| `accept the Android SDK licences` (TODO in the bootstrap) | The bootstrap had no terminal: run it in one, or pass `--accept-android-licenses` once you have read them |
| Gradle: licences not accepted for a new package | `sdkmanager --licenses`, then build again |
| `the checkout pins Flutter X but the image has Y` | Pull a newer image (or build one from the checkout) and recreate the container |
| The first `flutter pub get` downloads everything | Run `metra-bootstrap`, which copies the seeded pub cache into `~/.pub-cache` |
| `/dev/kvm is present but ... cannot open it` | Add `--group-add keep-groups` and check `ls -l /dev/kvm` on the host |
| `Wayland display reachable` fails | airtight-box: `airtight-box --gui-status metra`; after a new login, `airtight-box --restart metra` |
| `this shell lacked JAVA_HOME ...` | You entered without the image environment; open a login shell (`bash -l`) |
| Start over with a clean SDK and caches | Podman: `podman rm -f metra && podman volume rm metra-home`; airtight-box: remove the box and its home |

## Changes from the old dev container

The VS Code dev container configuration (`.devcontainer/`, the three
`devcontainer.json` variants, `docs/guides/devcontainer.md` and
`devcontainer-maintenance.md`) was replaced by this setup:

- The image is now `ghcr.io/paolo-santucci/metra`; `metra-devcontainer` is no
  longer updated.
- The base is plain `ubuntu:24.04` instead of the Microsoft dev container
  image. The user is `dev` instead of `vscode`, without sudo, and the checkout
  is mounted at `/workspace` instead of `/workspaces/metra`.
- Flutter lives in `/opt/flutter` instead of `/home/vscode/flutter`.
- The Android SDK is still installed by the bootstrap, now into
  `~/Android/Sdk` in a persistent home instead of the `metra-android-sdk` and
  `metra-gradle` volumes. `bash .devcontainer/bootstrap.sh` became
  `metra-bootstrap`, installed in the image; `--project-only` and
  `--android-only` became `--skip-android-sdk` and `--skip-project-setup`.
- The OAuth keys file moved from `.devcontainer/dart-defines.json` to
  `container/dart-defines.json`.
- `metra-smoke-test` replaces the inline smoke test of the old workflow, and
  CI now also builds a debug APK inside the image.
- The Podman instructions keep SELinux on (`:Z`) instead of
  `--security-opt label=disable`.
- scrcpy and Xwayland were added, so the emulator or a phone can be mirrored
  in a window with airtight-box `--gui wayland`.
