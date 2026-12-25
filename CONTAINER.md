# Development container

One image has everything that may be redistributed to develop, test and run
Métra on Linux: Flutter and Dart at the CI pin, JDK 17, the native sqlite and
SQLCipher libraries the tests load, lcov, lefthook and the command-line tools. The Android SDK cannot ship in an image (its licence
forbids redistribution), so a bootstrap script installs it into your home
after you accept its licences. The same script sets up your personal state
(git identity, GitHub login, Flutter settings, caches, the OAuth keys file),
which also lives in your home or your checkout, not in the image.

The image is published as **`ghcr.io/paolo-santucci/metra`**, built from
[`container/Containerfile`](container/Containerfile) following the
[common container rules](container/common/RULES.md). There are two Android
emulators ([Physical device and emulator](#physical-device-and-emulator)):
agents run a headless one inside the container, created with `/dev/kvm`; you
run the windowed one, with the GPU, in the `android-dev-support` distrobox.
iOS builds still need macOS and Xcode: they run on the macOS runner
(`ios.yml`).

- [What is in the image](#what-is-in-the-image)
- [Get the image](#get-the-image)
- [Use it with airtight-box](#use-it-with-airtight-box) (recommended for agents)
- [Use it with Podman](#use-it-with-podman)
- [Use it with Docker](#use-it-with-docker)
- [Cloud](#cloud) (Claude Code cloud sessions)
- [Bootstrap](#bootstrap)
- [Smoke tests](#smoke-tests)
- [Daily work](#daily-work)
- [Physical device and emulator](#physical-device-and-emulator)
- [Build the image locally](#build-the-image-locally)
- [How CI builds and publishes the image](#how-ci-builds-and-publishes-the-image)
- [Upgrading Flutter](#upgrading-flutter)
- [What the image does not contain](#what-the-image-does-not-contain)
- [Troubleshooting](#troubleshooting)
- [Changes: headless emulator for agents](#changes-headless-emulator-for-agents)
- [Changes: common container parts](#changes-common-container-parts)
- [Changes from the old dev container](#changes-from-the-old-dev-container)

## What is in the image

| Component | Details |
| --- | --- |
| Base | Ubuntu 24.04, `linux/amd64` only (Flutter and the Android SDK have no Linux arm64 builds) |
| Flutter | **3.41.9**, the pin of every CI workflow, checksum-verified, in `/opt/flutter`, with the Android engine artifacts precached. Analytics off; web, Linux, macOS and Windows targets off |
| Java | OpenJDK 17 (`JAVA_HOME`), what `android/app/build.gradle.kts` targets |
| Test libraries | `libsqlite3-dev` (the unversioned `libsqlite3.so` the Drift tests open, so no `LD_LIBRARY_PATH` workaround), `sqlite3`, `libsqlcipher-dev`, `lcov` (the coverage gate) |
| Tools | `git`, `git-filter-repo`, `gh` (from GitHub's apt repository), `vim`, `ripgrep` (`rg`), `just`, `make`, `lefthook` (the pre-commit formatter, checksum-verified), `shellcheck`, `jq`, `python3` with Pillow (`tools/compose-help-screenshot.py`), `curl`, `zip`/`unzip`, `openssh-client`, `bash-completion` |
| Android SDK | **Not in the image.** `metra-bootstrap` installs it into `~/Android/Sdk` once you accept the licences |
| Headless emulator | The libraries it loads and the `android-headless` command. The emulator and its system image are SDK packages: `metra-bootstrap` installs them when the container has `/dev/kvm` |
| Seeds | The pub cache for `pubspec.lock` (`/opt/pub-cache-seed`) and the Gradle distribution `android/gradle/wrapper` pins (`/opt/gradle-seed`). The bootstrap copies them into `~/.pub-cache` and `~/.gradle` |
| User | `dev`, uid/gid 1000, **no sudo** |
| Helpers | `metra-bootstrap`, `metra-smoke-test` |

Environment: `JAVA_HOME`, `FLUTTER_ROOT`, `METRA_FLUTTER_VERSION`,
`FLUTTER_SUPPRESS_ANALYTICS` and `DART_SUPPRESS_ANALYTICS` are set in the image,
and `PATH` has Flutter and Dart. `/etc/profile.d/10-metra.sh`, read by login
shells and by interactive bash, adds `ANDROID_HOME` and `ANDROID_SDK_ROOT`
(`~/Android/Sdk`, the Android Studio default) and puts `~/.pub-cache/bin` and
the SDK's `cmdline-tools` and `platform-tools` on `PATH`. Shells that do not inherit the image environment (`su -`, SSH, some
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
    --home-mode shared --gui none --kvm --pids 4096 --memory 16g

airtight-box --enter metra
metra-bootstrap --clone          # clone into ~/metra, install the SDK and the emulator
cd ~/metra
make test
```

- **Home:** `/home/metra` inside the container, `~/airtight-home/metra` on the
  host. With `--home-mode shared` you can open the checkout from the host as
  your own files, and the `android-dev-support` box can install the APKs you
  build. The image's `dev` account is renamed after the box (`metra`), like
  its home.
- **KVM, no GUI or GPU:** `--kvm` lets agents run the
  [headless emulator](#physical-device-and-emulator) inside the box. It runs
  the box in the `podman_isolated.process` SELinux domain (install its policy
  once, see airtight-box's README) and adds kernel surface: leave it out if
  agents never need to run the app; the bootstrap then skips the emulator.
  The windowed emulator runs in the android-dev-support distrobox.
- **Resources:** Gradle, the Dart analyzer and the emulator need more than
  the airtight-box defaults; `--pids` also counts threads. Without `--kvm`,
  `--memory 12g` is enough.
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
| `-v metra-home:/home/dev` | A named volume for the home: the Android SDK, the pub and Gradle caches, git configuration, GitHub login and Flutter settings survive a new container |
| `--memory`, `--pids-limit` | Gradle and the analyzer need room; the pids limit counts threads |

Add `--device /dev/kvm` (and `--memory 16g`) for the
[headless emulator](#physical-device-and-emulator).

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
`/etc/gitconfig` marks `/opt/flutter` safe). On Apple Silicon the amd64
image runs under emulation, slowly.

## Cloud

In a Claude Code cloud session the agent runs as root in a disposable machine,
and HTTPS goes through a session proxy that listens on `127.0.0.1` and
re-signs TLS with its own CA. The container therefore needs the host network,
the proxy variables and the session's certificates.

**Network access.** The environment must allow two hosts that the default list
does not include (project settings → cloud environment → *Allowed domains*):

| Host | Needed for |
| --- | --- |
| `pkg-containers.githubusercontent.com` | The image layers: `ghcr.io` only serves the manifest |
| `dl.google.com` | The Android command-line tools and SDK packages |

**Get the image.** Start Docker if `docker info` fails (`dockerd` in the
background). A daemon that was started without the proxy cannot download the
layers (`no such host`); `skopeo` uses the proxy and loads the image into it:

```bash
docker pull ghcr.io/paolo-santucci/metra:latest || {
    apt-get update && apt-get install -y skopeo
    skopeo copy docker://ghcr.io/paolo-santucci/metra:latest \
        docker-daemon:ghcr.io/paolo-santucci/metra:latest
}
```

**Start the container**, from the checkout:

```bash
chown -R 1000:1000 .                     # dev must be able to write
git config --global --add safe.directory "$PWD"   # for git outside the container

docker run -d --init --name metra --network host --user dev \
    -v "$PWD":/workspace -v metra-home:/home/dev \
    -v /root/.ccr/ca-bundle.crt:/etc/ssl/certs/ca-certificates.crt:ro \
    -v /etc/ssl/certs/java/cacerts:/etc/ssl/certs/java/cacerts:ro \
    -e HTTPS_PROXY -e https_proxy -e NO_PROXY -e no_proxy -e JAVA_TOOL_OPTIONS \
    -e SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    -e CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    --memory 12g --pids-limit 4096 \
    ghcr.io/paolo-santucci/metra:latest sleep infinity
```

`JAVA_TOOL_OPTIONS` carries the proxy and the truststore for Gradle and
`sdkmanager`. The proxy port belongs to the session: in a new one, recreate
the container. Files the agent creates outside the container belong to root:
repeat the `chown`, or work inside it.

**Set up and check:**

```bash
docker exec -w /workspace metra bash -lc 'metra-bootstrap --non-interactive --skip-smoke-test'
docker exec -w /workspace metra bash -lc 'metra-smoke-test --full'
```

- **Android licences:** the bootstrap stops at a TODO and installs no SDK
  packages. The agent never accepts them for you: read them at
  <https://developer.android.com/studio/terms> and tell it explicitly, and it
  runs the bootstrap again with `--accept-android-licenses`. Until then
  `--project` and `--full` fail on the SDK and on the debug APK; the analyzer
  and the tests work.
- **No `/dev/kvm`:** the headless emulator does not run here. To look at the
  app use *Device preview* (`AGENTS.md`).
- **Nothing persists:** the machine, the image and the `metra-home` volume
  disappear with the session. Commit and push what matters.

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
| Android SDK | Downloads the command-line tools into `~/Android/Sdk`, shows you the licences (`sdkmanager --licenses`), then installs `platform-tools`, `platforms;android-36` and `ndk;28.2.13676358` (read from the Flutter SDK, so they follow the Flutter pin) and `build-tools;35.0.0` (the default of AGP 8.11). Without a terminal it needs `--accept-android-licenses` |
| Headless emulator | Only with a usable `/dev/kvm`: installs the emulator and `system-images;android-36;google_apis;x86_64` into the same SDK (same licence), then creates the AVD `metra-api36` on the `pixel_6` profile, the one `tools/install-android-emulator.sh` creates and the help screenshots use. Without `/dev/kvm` it downloads nothing and leaves a TODO |
| Caches | Copies the image's pub cache and Gradle distribution into `~/.pub-cache` and `~/.gradle` |
| Project | `flutter pub get --enforce-lockfile`, `build_runner` code generation, `lefthook install`, and `container/dart-defines.json` from the example (git-ignored) |
| Smoke test | Runs `metra-smoke-test` at the level you choose |

```text
metra-bootstrap [options]
  --non-interactive    never prompt; steps that need input are reported instead
  --interactive        prompt even when stdin does not look like a terminal
  --repo DIR           the checkout
  --clone[=DIR]        clone the repository into DIR (default ~/metra)
  --skip-project-setup skip Métra's steps (Flutter settings, Android SDK,
                       caches, pub get, code generation, lefthook)
  --skip-smoke-test    do not run the smoke test at the end
  --smoke-level LEVEL  image | project | full  (default: image)
  --accept-android-licenses
                       accept the Android SDK licences without showing them
                       (only once you have read and agree to them:
                       https://developer.android.com/studio/terms)
  --skip-android-sdk   do not install or update the Android SDK
  --skip-android-emulator
                       do not install the headless Android emulator, its
                       system image or its virtual device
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
| *(default)* image | Non-root user, writable home, image environment, UTF-8 locale. `git`, `gh`, `git-filter-repo`, `vim`, `rg`, `just`, `curl`, `zip`/`unzip`, `jq`, `shellcheck`, `python3`, `sqlite3`, `lcov`, `lefthook`, `flutter`, `dart`, each one found and the main ones exercised (commit, history rewrite, search, headless edit, a recipe, lint). JDK 17 compiles and runs a class. Flutter is the version the image was built for, Dart runs a program, the Android engine artifacts are precached, analytics are suppressed. `libsqlite3.so` and `libsqlcipher.so` load by name, `sqlite3` runs a query, Pillow imports. The Android SDK in `~/Android/Sdk`, if installed (a warning if not): licence, packages, `adb`, `aapt2`. With `/dev/kvm`: `android-headless`, the emulator (`-version`, `-accel-check`, its libraries), the system image and the AVD (warnings while missing). The pub and Gradle seeds, and their copies in your home. Host: display, GPU render node, session bus (warnings only) |
| `--project` | Also: the Android SDK is required; the checkout is readable by git and writable; its Flutter pin (`quality.yml`) matches the image; `container/dart-defines.json` is git-ignored; the lefthook hook is installed; `flutter pub get` resolves the lockfile; `flutter test test/ci` (the CI and container guards) passes; `flutter build apk --debug` produces the APK |
| `--full` | Also what `quality.yml` runs: `build_runner build`, `dart format` (no changes), `flutter analyze`, `tools/check_license_headers.sh`, the whole `flutter test` suite |

```bash
metra-smoke-test                       # the image, in seconds, offline
metra-smoke-test --project             # plus the guard tests and a debug APK
metra-smoke-test --full                # plus what quality.yml runs
metra-smoke-test --emulator            # plus a boot of the headless emulator
```

`--emulator` can be added to any level: it boots the headless emulator, takes
a screenshot, checks that it is a real PNG and stops the emulator. It takes a
few minutes and fails without `/dev/kvm`.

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

**Two emulators**, for two jobs:

| | Headless, in this container | Windowed, in `android-dev-support` |
| --- | --- | --- |
| For | Agents and scripts: run the app, screenshots, integration tests | You, by hand |
| Needs | `/dev/kvm` (airtight-box `--kvm`) | The distrobox |
| Rendering | Software: slower, fine for screenshots and tests | The GPU, with its own window |
| Project code | Runs here: the container is the sandbox | Never |

**The headless emulator** is installed by the bootstrap when the container
has `/dev/kvm`: API 36, the AVD `metra-api36` on `pixel_6`
([guide](https://github.com/paolo-santucci/common-container/blob/main/docs/android-headless-emulator.md)).
`android-headless` drives it:

```bash
android-headless start                   # cold boot, waits for Android; prints emulator-5554
flutter run -d emulator-5554 --dart-define-from-file=container/dart-defines.json
android-headless screenshot /tmp/screen.png
android-headless stop
```

`android-headless status` tells whether it is booted; the emulator keeps
running after the terminal that started it closes, until `stop` or the box
stops. Its log is `~/.local/state/android-headless/emulator.log`.

**The windowed emulator** does not run in this container: a rootless,
SELinux-confined container has no X server and no DRM primary node, so its
renderer cannot use the GPU there. It runs in the **android-dev-support**
distrobox, shared by every project, with its own window, the side panel and
hardware rendering
([guide](https://github.com/paolo-santucci/common-container/blob/main/docs/android-dev-support.md)).
Build here, install from the box:

```bash
# in the metra container
flutter build apk --debug --dart-define-from-file=container/dart-defines.json

# in the android-dev-support box
android-emulator &
adb wait-for-device
adb install -r /run/host/var/home/$USER/airtight-home/metra/metra/build/app/outputs/flutter-apk/app-debug.apk
adb shell monkey -p com.paolosantucci.metraapp 1
```

- The path is the APK seen from the box: your host home is under `/run/host`
  (on Silverblue `/run/host/var/home/<you>`), and with airtight-box
  `--home-mode shared` the container's home is `~/airtight-home/metra`.
- **Screenshots** (the help pages): `adb exec-out screencap -p > screen.png`
  in the box, or `android-headless screenshot` in this container (same AVD
  profile, software rendering).
- **Other system images and AVDs:** `android-dev-support-bootstrap --api N`,
  or Android Studio's Device Manager, in the box.
- Never run this repository's scripts (`flutter`, `tools/*.sh`, Gradle) in
  the box: it is not a sandbox, and agents can change those files.

## Build the image locally

The build context is the repository root, and the common parts come from the
`container/common` submodule:

```bash
git submodule update --init
podman build -f container/Containerfile -t metra .
```

Then use `localhost/metra` instead of `ghcr.io/paolo-santucci/metra:latest` in
the commands above. Build arguments:

| Argument | Default |
| --- | --- |
| `FLUTTER_VERSION` / `FLUTTER_SHA256` | `3.41.9` and its checksum (keep in step with the workflow pins) |
| `LEFTHOOK_VERSION` / `LEFTHOOK_SHA256` | `2.3.2` and its checksum |

Only `pubspec.yaml`, `pubspec.lock`, `android/gradle/wrapper/gradle-wrapper.properties`,
the files in `container/` and the common parts are sent to the build
(`.dockerignore`, which Podman reads too).

## How CI builds and publishes the image

`.github/workflows/container.yml`:

| Trigger | Builds and tests | Publishes |
| --- | --- | --- |
| Push to `main` touching `container/**`, `.dockerignore`, `.gitmodules`, the workflow or `android/gradle/wrapper/**` (the Gradle version the image caches) | yes | `latest`, `flutter-<version>`, `sha-<commit>` |
| Pull request to `main` touching the same paths | yes | no |
| Weekly schedule (Monday 04:17 UTC): Ubuntu security fixes, new `gh` and JDK patch releases | yes | `latest`, `flutter-<version>`, `sha-<commit>`, `YYYYMMDD` |
| Manual run (**Actions → Container image → Run workflow**) | yes | when run on `main` |

The image is the environment, not the application: a change to the sources,
to `pubspec.yaml` or `pubspec.lock`, or to any other file outside the paths above does not
rebuild it. The seeds catch up at the weekly rebuild; until then the
bootstrap and the package manager fetch what is missing.

Every run lints the scripts in `container/` with shellcheck (following the
common frameworks), executes the image smoke test, then the bootstrap and the
`--project` smoke test against the checkout, with `/dev/kvm`. The bootstrap
installs the Android SDK and the headless emulator inside the throwaway test
container, accepting the licences for that run as the Android workflows do;
nothing of it reaches the published image. Then `metra-smoke-test --emulator`
boots the emulator and takes a screenshot, kept as an artifact: the weekly run
catches a broken emulator or system image release. A manual run can also tick
*full_check* (what `quality.yml` runs). Nothing is published unless every
step passes. Dependabot (`.github/dependabot.yml`) opens a pull request when
`container/common` changes; the same workflow tests it.

`test/ci/container_test.dart`, part of `flutter test`, guards the setup: the
image's Flutter pin matches `quality.yml`, the image is built on the common
parts (which install and exercise the required tools),
the Android SDK and sudo stay out of the image, the headless emulator is
wired in and booted by CI with KVM, pull requests never publish, and
`container/dart-defines.json` is git-ignored.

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

- **The Android SDK:** its licence forbids redistribution; `metra-bootstrap`
  installs it into your home.
- **The emulator and its system image:** same licence as the SDK;
  `metra-bootstrap` installs them into your home when the container has
  `/dev/kvm`. The image only carries the libraries they load and
  `android-headless`. The windowed emulator runs in the android-dev-support
  distrobox.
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
| `no such host` for `pkg-containers.githubusercontent.com` in a cloud session | Allow the host and load the image with `skopeo` ([Cloud](#cloud)) |
| `Permission denied` on `/workspace` | Rootless Podman: use `--userns=keep-id:uid=1000,gid=1000` and mount with `:Z` |
| Workspace files owned by a high uid such as `100999` on the host | `keep-id` is missing from the `podman run` command |
| `git` refuses the checkout (`dubious ownership`) | Run `metra-bootstrap` (marks it safe) |
| `the Android SDK is not installed` | Run `metra-bootstrap` in a terminal and accept the licences |
| `accept the Android SDK licences` (TODO in the bootstrap) | The bootstrap had no terminal: run it in one, or pass `--accept-android-licenses` once you have read them |
| Gradle: licences not accepted for a new package | `sdkmanager --licenses`, then build again |
| `the checkout pins Flutter X but the image has Y` | Pull a newer image (or build one from the checkout) and recreate the container |
| The first `flutter pub get` downloads everything | Run `metra-bootstrap`, which copies the seeded pub cache into `~/.pub-cache` |
| `podman build` fails on `container/common/...` | The submodule is not checked out: `git submodule update --init` |
| `adb install` in the box cannot find the APK | Create the container with `--home-mode shared`, and check the path under `/run/host` |
| `no /dev/kvm in this container` (TODO in the bootstrap), `no usable /dev/kvm` from `android-headless` | Recreate the box with `--kvm` (same name and image; the home is kept), then run `metra-bootstrap` |
| `the emulator exited before Android booted` | Read the log lines it prints (full log in `~/.local/state/android-headless/emulator.log`); too little `--memory` or `--pids` also kills it |
| `Running multiple emulators with the same AVD` | `tools/install-android-emulator.sh --boot` and `android-headless` both started one on `metra-api36`: stop one of them |
| `this shell lacked JAVA_HOME ...` | You entered without the image environment; open a login shell (`bash -l`) |
| Start over with a clean SDK and caches | Podman: `podman rm -f metra && podman volume rm metra-home`; airtight-box: remove the box and its home |

## Changes: headless emulator for agents

Agents can run the app again inside the container, without a window: with
`/dev/kvm` the bootstrap installs the emulator, the API 36 system image and
the AVD `metra-api36`, `android-headless` starts it and takes screenshots, and
`metra-smoke-test --emulator` is back as a boot test (CI runs it, weekly too).
The airtight-box command adds `--kvm` and `--memory 16g`. The windowed
emulator stays in the android-dev-support distrobox.

## Changes: common container parts

The scripts are now built on
[common-container](https://github.com/paolo-santucci/common-container),
included as the `container/common` submodule: the common packages (now with
`just`), the user, the profile installation, the bootstrap and smoke-test
frameworks and the Flutter, Android SDK and Gradle stacks are shared by every
project.

- **The windowed emulator moved out of the image**, with Mesa, `scrcpy`,
  Xwayland and `wayland-info`: it runs in the android-dev-support distrobox.
  `metra-bootstrap --with-emulator` and the workflow's *emulator_check* are
  gone (the headless emulator above replaces them).
  `tools/install-android-emulator.sh` still works where the SDK and the
  emulator run together.
- `--skip-project-setup` now skips all of Métra's steps, the Android SDK
  included (it used to skip only pub get, code generation and lefthook).
- The `USERNAME`, `USER_UID` and `USER_GID` build arguments are gone: the
  user is always `dev`, uid/gid 1000.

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
