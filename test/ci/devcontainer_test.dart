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

// Guards for the dev container (.devcontainer/) and the workflow that
// publishes its image to GHCR (.github/workflows/devcontainer.yml):
//
//   * the Flutter version baked into the image follows the CI pin, so a
//     Flutter upgrade cannot leave the dev container behind;
//   * the Android SDK is never baked into the image (its licence forbids
//     redistribution) — bootstrap.sh installs it into a volume instead;
//   * pull requests build the image but never push it;
//   * the local OAuth keys file stays out of git.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('dev container guards', () {
    late String dockerfile;
    late String workflow;

    setUpAll(() {
      dockerfile = File('.devcontainer/Dockerfile').readAsStringSync();
      workflow = File('.github/workflows/devcontainer.yml').readAsStringSync();
    });

    test('Dockerfile Flutter pin matches quality.yml', () {
      final quality = File('.github/workflows/quality.yml').readAsStringSync();
      final ciPin = RegExp(r"flutter-version: '([^']+)'").firstMatch(quality);
      final imagePin = RegExp(
        r'^ARG FLUTTER_VERSION=(\S+)$',
        multiLine: true,
      ).firstMatch(dockerfile);
      expect(ciPin, isNotNull, reason: 'quality.yml must pin flutter-version');
      expect(
        imagePin,
        isNotNull,
        reason: 'Dockerfile must pin FLUTTER_VERSION',
      );
      expect(
        imagePin!.group(1),
        equals(ciPin!.group(1)),
        reason: 'AGENTS.md: bump the dev container Flutter pin (and its '
            'FLUTTER_SHA256) together with the workflow pins',
      );
    });

    test('Dockerfile installs the required developer tools', () {
      for (final pkg in ['vim', 'ripgrep', 'git-filter-repo', 'git']) {
        expect(
          RegExp('(^|\\s)${RegExp.escape(pkg)}(\\s|\$)', multiLine: true)
              .hasMatch(dockerfile),
          isTrue,
          reason: '$pkg must be installed in the image',
        );
      }
      expect(
        dockerfile,
        contains('apt-get install -y --no-install-recommends gh'),
      );
      for (final probe in [
        'vim --version',
        'gh --version',
        'git --version',
        'git filter-repo --version',
        'rg --version',
      ]) {
        expect(workflow, contains(probe), reason: 'smoke test: $probe');
      }
    });

    test('Dockerfile does not download or install the Android SDK', () {
      expect(dockerfile, isNot(contains('sdkmanager --install')));
      expect(dockerfile, isNot(contains('commandlinetools-linux')));
    });

    test('bootstrap script installs the Android SDK', () {
      final bootstrap = File('.devcontainer/bootstrap.sh').readAsStringSync();
      expect(bootstrap, contains('commandlinetools-linux'));
      expect(bootstrap, contains('--licenses'));
    });

    test('workflow pushes to GHCR, but never from a pull request', () {
      expect(workflow, contains('registry: ghcr.io'));
      expect(workflow, contains('packages: write'));
      expect(
        workflow,
        contains("if: github.event_name != 'pull_request'"),
        reason: 'login and push must be skipped on pull requests',
      );
    });

    test('Docker and Podman configs use the image the workflow publishes', () {
      expect(workflow, contains('/metra-devcontainer'));
      for (final path in [
        '.devcontainer/devcontainer.json',
        '.devcontainer/podman/devcontainer.json',
      ]) {
        expect(
          File(path).readAsStringSync(),
          contains(
            '"image": "ghcr.io/paolo-santucci/metra-devcontainer:latest"',
          ),
          reason: path,
        );
      }
    });

    test('Podman config maps the host user onto vscode via keep-id', () {
      final config =
          File('.devcontainer/podman/devcontainer.json').readAsStringSync();
      expect(config, contains('--userns=keep-id:uid=1000,gid=1000'));
      expect(
        config,
        contains('"updateRemoteUserUID": false'),
        reason: 'remapping the UID on top of keep-id breaks file ownership',
      );
    });

    test('local OAuth keys file is git-ignored', () {
      final gitignore = File('.gitignore').readAsStringSync();
      expect(gitignore, contains('.devcontainer/dart-defines.json'));
    });
  });
}
