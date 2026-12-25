// Copyright (C) 2026  Paolo Santucci
//
// This file is part of Métra.
//
// Métra is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published
// by the Free Software Foundation, either version 3 of the License,
// or (at your option) any later version.
//
// Métra is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with Métra. If not, see <https://www.gnu.org/licenses/>.

// Guards for the development container (container/) and the workflow that
// publishes its image to GHCR (.github/workflows/container.yml):
//
//   * the Flutter version baked into the image follows the CI pin, so a
//     Flutter upgrade cannot leave the container behind;
//   * the Android SDK is never baked into the image (its licence forbids
//     redistribution) — metra-bootstrap installs it into the user's home;
//   * the image is built on the common container parts (the container/common
//     submodule, paolo-santucci/common-container), which install and exercise
//     the required developer tools, and has no passwordless sudo;
//   * agents get the headless Android emulator of the common
//     android-emulator stack, and CI boots it with KVM;
//   * pull requests build the image but never push it;
//   * the local OAuth keys file stays out of git.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('container guards', () {
    late String containerfile;
    late String bootstrap;
    late String smokeTest;
    late String workflow;

    setUpAll(() {
      containerfile = File('container/Containerfile').readAsStringSync();
      bootstrap = File('container/bootstrap.sh').readAsStringSync();
      smokeTest = File('container/smoke-test.sh').readAsStringSync();
      workflow = File('.github/workflows/container.yml').readAsStringSync();
    });

    test('Containerfile Flutter pin matches quality.yml', () {
      final quality = File('.github/workflows/quality.yml').readAsStringSync();
      final ciPin = RegExp(r"flutter-version: '([^']+)'").firstMatch(quality);
      final imagePin = RegExp(
        r'^ARG FLUTTER_VERSION=(\S+)$',
        multiLine: true,
      ).firstMatch(containerfile);
      expect(ciPin, isNotNull, reason: 'quality.yml must pin flutter-version');
      expect(
        imagePin,
        isNotNull,
        reason: 'Containerfile must pin FLUTTER_VERSION',
      );
      expect(
        imagePin!.group(1),
        equals(ciPin!.group(1)),
        reason: 'AGENTS.md: bump the container Flutter pin (and its '
            'FLUTTER_SHA256) together with the workflow pins',
      );
    });

    test('the image uses the common container parts', () {
      // base-ubuntu.sh installs vim, gh, git, git-filter-repo, ripgrep and
      // just; lib/smoke.sh exercises each of them.
      expect(containerfile, contains('COPY container/common/install/'));
      expect(
        containerfile,
        contains('/usr/local/lib/common-container/install/base-ubuntu.sh'),
        reason: 'the required developer tools come from the common base',
      );
      expect(
        containerfile,
        contains('/usr/local/lib/common-container/install/user.sh'),
      );
      expect(smokeTest, contains(r'. "$CC_ROOT/lib/smoke.sh"'));
      expect(bootstrap, contains(r'. "$CC_ROOT/lib/bootstrap.sh"'));
      expect(
        File('.gitmodules').readAsStringSync(),
        contains('https://github.com/paolo-santucci/common-container'),
      );
    });

    test('Containerfile does not download or install the Android SDK', () {
      expect(containerfile, isNot(contains('sdkmanager')));
      expect(containerfile, isNot(contains('commandlinetools-linux')));
    });

    test('Containerfile gives the development user no sudo', () {
      expect(containerfile, isNot(contains('NOPASSWD')));
      expect(containerfile, isNot(contains('sudoers')));
    });

    test('bootstrap installs the Android SDK after the licences', () {
      // The common android-sdk stack downloads the command-line tools and
      // installs packages only once the licences are accepted
      // (--accept-android-licenses or the interactive sdkmanager --licenses).
      expect(
        bootstrap,
        contains(r'. "$CC_ROOT/stacks/android-sdk/bootstrap.sh"'),
      );
      expect(bootstrap, contains('cc_android_sdk_step'));
    });

    test('agents get the headless emulator, and CI boots it', () {
      // The emulator and its system image are installed by the bootstrap,
      // after the SDK licences, like the rest of the SDK; the image only
      // carries their libraries and the android-headless command.
      expect(containerfile, contains('install/android-emulator-runtime.sh'));
      expect(containerfile, contains('/usr/local/bin/android-headless'));
      expect(
        bootstrap,
        contains(r'. "$CC_ROOT/stacks/android-emulator/bootstrap.sh"'),
      );
      expect(bootstrap, contains('cc_android_emulator_step'));
      expect(
        smokeTest,
        contains(r'. "$CC_ROOT/stacks/android-emulator/smoke.sh"'),
      );
      expect(smokeTest, contains('cc_android_emulator_smoke'));
      expect(workflow, contains('--device /dev/kvm'));
      expect(workflow, contains('metra-smoke-test --emulator'));
    });

    test('--skip-android leaves out the APK build, and nothing else', () {
      expect(
        smokeTest,
        contains(r'. "$CC_ROOT/stacks/android-sdk/smoke.sh"'),
        reason: 'the common Android SDK checks own the option',
      );
      expect('CC_SKIP_ANDROID'.allMatches(smokeTest), hasLength(1));
      expect(
        smokeTest,
        matches(
          RegExp(
            r'if \(\(CC_SKIP_ANDROID\)\); then\n'
            r'\s+cc_skip "debug APK \(--skip-android\)"\n'
            r'\s+else\n'
            r'\s+rm -f "\$apk"\n'
            r'\s+cc_check "flutter build apk --debug"',
          ),
        ),
      );
    });

    test('workflow pushes to GHCR, but never from a pull request', () {
      expect(workflow, contains('registry: ghcr.io'));
      expect(workflow, contains('packages: write'));
      expect(
        workflow,
        contains("github.event_name != 'pull_request'"),
        reason: 'login and push must be skipped on pull requests',
      );
    });

    test('workflow and guide use the image name without a suffix', () {
      expect(workflow, contains(r'ghcr.io/${OWNER,,}/metra"'));
      expect(
        File('CONTAINER.md').readAsStringSync(),
        contains('ghcr.io/paolo-santucci/metra:latest'),
      );
    });

    test('local OAuth keys file is git-ignored', () {
      final gitignore = File('.gitignore').readAsStringSync();
      expect(gitignore, contains('container/dart-defines.json'));
    });
  });
}
