<!-- ======================================================================
     INTERNAL DEVELOPER GUIDE — NOT FOR PUBLICATION
     docs/guides/ is excluded from the GitHub Pages build.
     ====================================================================== -->

# Dev Container — Build, Publishing and Maintenance

**Audience:** the maintainer.

**Purpose:** how the dev container image is built and published to GHCR, the one-time GitHub setup, and what to update when toolchain versions change. For *using* the container see [devcontainer.md](devcontainer.md).

**Files:** `.devcontainer/` · **Workflow:** `.github/workflows/devcontainer.yml` · **Guard tests:** `test/ci/devcontainer_test.dart`

---

## 1. Build and publish workflow

`.github/workflows/devcontainer.yml`:

| Trigger | What happens |
| --- | --- |
| Push to `main` touching `.devcontainer/**`, `pubspec.yaml`, `pubspec.lock` or the workflow | build → smoke test → push |
| Pull request touching `.devcontainer/**` or the workflow | build → smoke test, **no push** |
| Monthly schedule (day 3, 04:17 UTC) | rebuild to pick up base-image security fixes |
| Manual (`workflow_dispatch`) | build → smoke test → push |

Tags pushed to `ghcr.io/paolo-santucci/metra-devcontainer`:

- `latest` — what the `devcontainer.json` files use
- `flutter-<version>` — e.g. `flutter-3.41.9`, for a frozen toolchain
- `sha-<short>` — exact commit, for bisecting

The smoke test runs inside the freshly built image: Flutter, Java, lefthook, vim, gh, git, git-filter-repo, ripgrep, the sqlite library, an **offline** `flutter pub get --enforce-lockfile` against the warm cache, a `bootstrap.sh --dry-run`, and `PATH` in a login shell.

Authentication uses the workflow's `GITHUB_TOKEN` (`packages: write`): no secret to configure.

---

## 2. One-time setup after the first publish

GHCR creates new packages as **private**. To let VS Code, Podman, Codespaces and contributors pull without logging in:

1. GitHub → your profile → *Packages* → `metra-devcontainer` → *Package settings*.
2. *Danger zone* → **Change visibility → Public**.
3. Check that *Manage Actions access* lists `paolo-santucci/metra` with **Write** (normally automatic, via the `org.opencontainers.image.source` label).

If it stays private, every user must log in first:

```bash
echo <PAT with read:packages> | docker login ghcr.io -u <user> --password-stdin
# or: podman login ghcr.io
```

---

## 3. Maintenance

**Flutter upgrade.** Along with the workflow pins listed in `AGENTS.md`, update in `.devcontainer/Dockerfile`:

- `ARG FLUTTER_VERSION=...`
- `ARG FLUTTER_SHA256=...` — from `https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json` (`sha256` of the matching `archive`)

`test/ci/devcontainer_test.dart` fails if `FLUTTER_VERSION` and `quality.yml` disagree. After the new image is published, run `bash .devcontainer/bootstrap.sh --android-only` in the new container to pull a newer platform/NDK if Flutter raised them.

**lefthook upgrade.** Bump `LEFTHOOK_VERSION` and `LEFTHOOK_SHA256` (SHA-256 of `https://registry.npmjs.org/lefthook-linux-x64/-/lefthook-linux-x64-<version>.tgz`).

**Android command-line tools.** Bump `CMDLINE_TOOLS_BUILD` in `bootstrap.sh`.

**New file copied into the image.** The build context is the repo root filtered by `.devcontainer/Dockerfile.dockerignore` (an allowlist): add a `!path` line for it, or `COPY` fails.

**New system package.** Add it to the `apt-get install` list in the `Dockerfile` with a one-line reason in the comment above it, and to the table in [devcontainer.md](devcontainer.md) §1.

**New `devcontainer.json` setting.** Keep the three configurations (`devcontainer.json`, `podman/`, `local-build/`) in step; they differ only in `image`/`build`, `runArgs` and `updateRemoteUserUID`.

**Testing a Dockerfile change locally.**

```bash
docker build -f .devcontainer/Dockerfile -t metra-devcontainer:test .
# or: podman build -f .devcontainer/Dockerfile -t metra-devcontainer:test .
```

Then open the repo with the **Métra (local build)** configuration, or follow [devcontainer.md](devcontainer.md) §4.5 for Podman.
