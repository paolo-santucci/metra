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

// Entry point for the store screenshots, never shipped: built only by
// store-assets/capture/build_*.sh. It runs the real app on invented data.
//
// The app shows a different state at each launch after a data wipe, so the
// Maestro flow does not have to type anything:
//   1. first run, no data (onboarding)
//   2. seeded data, calendar
//   3. seeded data, entry form of a day with flow
//   4. seeded data, calendar in the dark theme

import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:metra/app.dart';
import 'package:metra/core/util/nullable.dart';
import 'package:metra/data/database/app_database.dart';
import 'package:metra/domain/use_cases/import_daily_logs.dart';
import 'package:metra/providers/repository_providers.dart';
import 'package:metra/providers/use_case_providers.dart';
import 'package:path_provider/path_provider.dart';

import 'demo_data.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  AppDatabase.initializeSQLCipher();

  final launch = await _nextLaunch();
  final now = DateTime.now();
  final today = DateTime.utc(now.year, now.month, now.day);
  if (launch > 1) await _seed(today, dark: launch >= 4);

  runApp(const MetraApp());

  if (launch == 3) {
    await Future<void>.delayed(const Duration(seconds: 3));
    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    final day = demoEntryDay(today).toIso8601String().substring(0, 10);
    await GoRouter.of(context).push<void>('/daily-entry/$day');
  }
}

Future<int> _nextLaunch() async {
  final dir = await getApplicationSupportDirectory();
  final file = File('${dir.path}/store_demo_launch');
  final launch =
      (file.existsSync() ? int.parse(file.readAsStringSync()) : 0) + 1;
  file.writeAsStringSync('$launch', flush: true);
  return launch;
}

Future<void> _seed(DateTime today, {required bool dark}) async {
  final container = ProviderContainer();
  final italian = PlatformDispatcher.instance.locale.languageCode == 'it';
  final import = await container.read(importDailyLogsProvider.future);
  await import.execute(
    rows: demoRows(today, italian: italian),
    mode: ImportMode.deleteAndImport,
  );
  final settings = await container.read(appSettingsRepositoryProvider.future);
  final current = await settings.getOrCreate();
  await settings.updateSettings(
    current.copyWith(darkMode: Nullable<bool>(dark)),
  );
  await settings.markOnboardingComplete();
  container.dispose();
}
