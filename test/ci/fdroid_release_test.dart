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
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// F-Droid reads these files as plain text and compares our APK with its own
// build, so a change that looks harmless here can stop updates there.
void main() {
  final gradle = File('android/app/build.gradle.kts').readAsStringSync();
  final workflow =
      File('.github/workflows/android-release.yml').readAsStringSync();

  test('versionCode and versionName stay plain literals', () {
    expect(RegExp(r'versionCode = \d+\n').hasMatch(gradle), isTrue);
    expect(RegExp(r'versionName = "[\d.]+"\n').hasMatch(gradle), isTrue);
  });

  test('the current version has a changelog for every APK and language', () {
    final code = RegExp(r'versionCode = (\d+)\n').firstMatch(gradle)!.group(1)!;
    for (final locale in ['en-US', 'it-IT']) {
      for (final suffix in ['1', '2', '3']) {
        final file = File(
          'fastlane/metadata/android/$locale/changelogs/$code$suffix.txt',
        );
        expect(file.existsSync(), isTrue, reason: '${file.path} is missing');
        expect(file.readAsStringSync().length, lessThanOrEqualTo(500));
      }
    }
  });

  test('short descriptions fit the 80-character limit', () {
    for (final locale in ['en-US', 'it-IT']) {
      final text = File(
        'fastlane/metadata/android/$locale/short_description.txt',
      ).readAsStringSync().trim();
      expect(text.length, lessThanOrEqualTo(80));
      expect(text, isNot(endsWith('.')));
    }
  });

  test('the APK carries no Google-encrypted dependency block', () {
    expect(gradle, contains('includeInApk = false'));
  });

  test('fonts are never downloaded at run time', () {
    expect(
      File('lib/main.dart').readAsStringSync(),
      contains('GoogleFonts.config.allowRuntimeFetching = false;'),
    );
    for (final font in ['Light', 'Regular', 'Medium', 'SemiBold', 'Italic']) {
      expect(File('test/goldens_fonts/Inter-$font.ttf').existsSync(), isTrue);
    }
  });

  test('the release build uses the path and flags of the F-Droid recipe', () {
    final recipe = File('docs/guides/fdroid-publishing.md').readAsStringSync();
    for (final text in [
      '/tmp/build',
      '--split-per-abi',
      '--dart-define-from-file=config/oauth-client-ids.json',
    ]) {
      expect(workflow, contains(text));
      expect(recipe, contains(text));
    }
    expect(workflow, contains(r"tags: ['v[0-9]+.[0-9]+.[0-9]+']"));
  });

  test('flutter version stays in lockstep with quality.yml', () {
    final pin = RegExp(r"flutter-version: '[^']+'").firstMatch(
      File('.github/workflows/quality.yml').readAsStringSync(),
    );
    expect(workflow, contains(pin!.group(0)!));
  });

  test('the OAuth file has only the two public client ids', () {
    final ids = jsonDecode(
      File('config/oauth-client-ids.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(ids.keys, ['DROPBOX_APP_KEY', 'GOOGLE_OAUTH_CLIENT_ID']);
  });
}
