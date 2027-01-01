<!-- INTERNAL DEVELOPER GUIDE — excluded from the GitHub Pages site (docs/_config.yml). -->

# F-Droid publishing — internal guide

F-Droid builds Mētra from a tag of this repository with the recipe below, which
lives in their repository ([fdroiddata](https://gitlab.com/fdroid/fdroiddata)) as
`metadata/com.paolosantucci.metraapp.yml`. If its APK is identical to the one in
our GitHub release, it publishes ours, with our signature (reproducible build).

## Every release

1. In `android/app/build.gradle.kts` raise `versionCode` by one and set
   `versionName`. Keep both as plain literals: F-Droid reads them with a regex.
2. Add the release notes, at most 500 characters, for each language in
   `fastlane/metadata/android/<locale>/changelogs/`. The file names are the
   version code followed by 1, 2 and 3: for 16 they are `161.txt`, `162.txt`
   and `163.txt`.
3. Merge, then tag that commit `vX.Y.Z`. The tag also uploads iOS to TestFlight.
4. `android-release.yml` creates the GitHub release with the three signed APKs.
   F-Droid finds the tag by itself. Never replace the APKs of a published release.

Release candidates (`v1.3.0-rc1`) are ignored by both.

## Rules that keep the build reproducible

- The release is built in `/tmp/build`, one ABI at a time, with the flags of the
  recipe. Change them in the workflow and in fdroiddata together.
- The recipe reads the Flutter version from `android-release.yml`.
- `config/oauth-client-ids.json` holds the Dropbox app key and the Google client
  id. They are public identifiers, present in every APK. Never put a secret there.
- The signing key cannot be changed after the first F-Droid release.

## Store listing

F-Droid reads texts, icon and screenshots from `fastlane/metadata/android/` at the
released tag.

## Recipe

```yaml
AntiFeatures:
  NonFreeNet:
    en-US: Optional encrypted backup to Dropbox or Google Drive, off by default.
Categories:
  - Health Manager
License: GPL-3.0-or-later
AuthorName: Paolo Santucci
AuthorEmail: apps@paolosantucci.com
WebSite: https://metra.paolosantucci.com
SourceCode: https://github.com/paolo-santucci/metra
IssueTracker: https://github.com/paolo-santucci/metra/issues
Changelog: https://github.com/paolo-santucci/metra/releases
Donate: https://ko-fi.com/D1D31YPYRX

AutoName: Mētra

RepoType: git
Repo: https://github.com/paolo-santucci/metra.git

Builds:
  - versionName: 1.2.1
    versionCode: 161
    commit: FULL_COMMIT_HASH_OF_THE_TAG
    output: build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk
    binary: https://github.com/paolo-santucci/metra/releases/download/v%v/app-armeabi-v7a-release.apk
    srclibs:
      - flutter@stable
    rm:
      - ios
    prebuild:
      - flutterVersion=$(sed -n -E "s/.*flutter-version:\ '(.*)'/\1/p" .github/workflows/android-release.yml)
      - '[[ $flutterVersion ]]'
      - git -C $$flutter$$ checkout -f $flutterVersion
      - cd ..
      - mv com.paolosantucci.metraapp /tmp/build
      - pushd /tmp/build
      - export PUB_CACHE=$(pwd)/.pub-cache
      - $$flutter$$/bin/flutter config --no-analytics
      - $$flutter$$/bin/flutter pub get --enforce-lockfile
      - popd
      - mv /tmp/build com.paolosantucci.metraapp
    scandelete:
      - .pub-cache
    build:
      - cd ..
      - mv com.paolosantucci.metraapp /tmp/build
      - pushd /tmp/build
      - export PUB_CACHE=$(pwd)/.pub-cache
      - $$flutter$$/bin/flutter build apk --release --split-per-abi --target-platform=android-arm --dart-define-from-file=config/oauth-client-ids.json
      - popd
      - mv /tmp/build com.paolosantucci.metraapp

  - versionName: 1.2.1
    versionCode: 162
    commit: FULL_COMMIT_HASH_OF_THE_TAG
    output: build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
    binary: https://github.com/paolo-santucci/metra/releases/download/v%v/app-arm64-v8a-release.apk
    srclibs:
      - flutter@stable
    rm:
      - ios
    prebuild:
      - flutterVersion=$(sed -n -E "s/.*flutter-version:\ '(.*)'/\1/p" .github/workflows/android-release.yml)
      - '[[ $flutterVersion ]]'
      - git -C $$flutter$$ checkout -f $flutterVersion
      - cd ..
      - mv com.paolosantucci.metraapp /tmp/build
      - pushd /tmp/build
      - export PUB_CACHE=$(pwd)/.pub-cache
      - $$flutter$$/bin/flutter config --no-analytics
      - $$flutter$$/bin/flutter pub get --enforce-lockfile
      - popd
      - mv /tmp/build com.paolosantucci.metraapp
    scandelete:
      - .pub-cache
    build:
      - cd ..
      - mv com.paolosantucci.metraapp /tmp/build
      - pushd /tmp/build
      - export PUB_CACHE=$(pwd)/.pub-cache
      - $$flutter$$/bin/flutter build apk --release --split-per-abi --target-platform=android-arm64 --dart-define-from-file=config/oauth-client-ids.json
      - popd
      - mv /tmp/build com.paolosantucci.metraapp

  - versionName: 1.2.1
    versionCode: 163
    commit: FULL_COMMIT_HASH_OF_THE_TAG
    output: build/app/outputs/flutter-apk/app-x86_64-release.apk
    binary: https://github.com/paolo-santucci/metra/releases/download/v%v/app-x86_64-release.apk
    srclibs:
      - flutter@stable
    rm:
      - ios
    prebuild:
      - flutterVersion=$(sed -n -E "s/.*flutter-version:\ '(.*)'/\1/p" .github/workflows/android-release.yml)
      - '[[ $flutterVersion ]]'
      - git -C $$flutter$$ checkout -f $flutterVersion
      - cd ..
      - mv com.paolosantucci.metraapp /tmp/build
      - pushd /tmp/build
      - export PUB_CACHE=$(pwd)/.pub-cache
      - $$flutter$$/bin/flutter config --no-analytics
      - $$flutter$$/bin/flutter pub get --enforce-lockfile
      - popd
      - mv /tmp/build com.paolosantucci.metraapp
    scandelete:
      - .pub-cache
    build:
      - cd ..
      - mv com.paolosantucci.metraapp /tmp/build
      - pushd /tmp/build
      - export PUB_CACHE=$(pwd)/.pub-cache
      - $$flutter$$/bin/flutter build apk --release --split-per-abi --target-platform=android-x64 --dart-define-from-file=config/oauth-client-ids.json
      - popd
      - mv /tmp/build com.paolosantucci.metraapp

AllowedAPKSigningKeys: SHA256_OF_THE_SIGNING_CERTIFICATE

AutoUpdateMode: Version
UpdateCheckMode: Tags ^v[0-9]+\.[0-9]+\.[0-9]+$
VercodeOperation:
  - '%c * 10 + 1'
  - '%c * 10 + 2'
  - '%c * 10 + 3'
UpdateCheckData: android/app/build.gradle.kts|versionCode\s*=\s*(\d+)|.|versionName\s*=\s*"([^"]+)"
CurrentVersion: 1.2.1
CurrentVersionCode: 163
```
