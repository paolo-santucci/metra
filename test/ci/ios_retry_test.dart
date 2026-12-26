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

// Guards for the workflow that starts again the iOS runs GitHub had no macOS
// runner for (.github/workflows/ios-retry.yml). The script it calls,
// tools/rerun-ios-without-runner.sh, runs here against a fake `gh`.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _noRunner = 'The job was not acquired by Runner of type hosted even '
    'after multiple attempts';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('ios_retry_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  /// Runs the script on one failed run and returns the ids started again.
  List<String> startedAgain({
    String event = 'push',
    String branch = 'main',
    int attempt = 1,
    String headSha = 'abc',
    List<String> messages = const [_noRunner],
    bool dryRun = false,
    int expectedExit = 0,
    Map<String, String> environment = const {},
  }) {
    void write(String name, Object json) =>
        File('${tmp.path}/$name').writeAsStringSync(jsonEncode(json));

    write('runs', {
      'workflow_runs': [
        {
          'id': 7,
          'event': event,
          'head_branch': branch,
          'head_sha': 'abc',
          'run_attempt': attempt,
        },
      ],
    });
    write('jobs', {
      'jobs': [
        {'id': 99, 'conclusion': 'skipped'},
        for (var i = 0; i < messages.length; i++)
          {'id': i, 'conclusion': 'cancelled'},
      ],
    });
    for (var i = 0; i < messages.length; i++) {
      write('annotations-$i', [
        {'message': messages[i]},
      ]);
    }
    write('branch', {
      'commit': {'sha': headSha},
    });
    write('pulls', [
      {
        'head': {'sha': headSha},
      },
    ]);
    File('${tmp.path}/gh').writeAsStringSync(r'''
#!/usr/bin/env bash
d=$(dirname "$0")
case "$*" in
  *"-X POST"*) [ ! -e "$d/refuse" ] && echo "$*" >> "$d/posts" ;;
  */workflows/ios.yml/runs*) cat "$d/runs" ;;
  */jobs*) cat "$d/jobs" ;;
  */annotations) id=${2%/annotations}; cat "$d/annotations-${id##*/}" ;;
  */actions/runs/7)
    n=$(cat "$d/looks" 2>/dev/null || echo 0); echo $((n + 1)) > "$d/looks"
    cat "$d/state-$n" ;;
  */branches/*) cat "$d/branch" ;;
  */pulls*) cat "$d/pulls" ;;
  *) exit 1 ;;
esac
''');
    Process.runSync('chmod', ['+x', '${tmp.path}/gh']);

    final result = Process.runSync(
      'bash',
      ['tools/rerun-ios-without-runner.sh'],
      environment: {
        'PATH': '${tmp.path}:${Platform.environment['PATH']}',
        'GITHUB_REPOSITORY': 'o/r',
        'DRY_RUN': '$dryRun',
        ...environment,
      },
    );
    expect(
      result.exitCode,
      expectedExit,
      reason: '${result.stdout}${result.stderr}',
    );

    final posts = File('${tmp.path}/posts');
    if (!posts.existsSync()) return [];
    return RegExp(r'runs/(\d+)/rerun-failed-jobs')
        .allMatches(posts.readAsStringSync())
        .map((m) => m[1]!)
        .toList();
  }

  /// Follows run 7 while it goes through [states] (one per look), and returns
  /// how many times it was started again.
  int watched(
    List<Map<String, Object>> states, {
    String message = _noRunner,
    int expectedExit = 0,
  }) {
    for (var i = 0; i < states.length; i++) {
      File('${tmp.path}/state-$i').writeAsStringSync(
        jsonEncode({
          'id': 7,
          'event': 'push',
          'head_branch': 'main',
          'head_sha': 'abc',
          'run_attempt': 1,
          ...states[i],
        }),
      );
    }
    startedAgain(
      messages: [message],
      expectedExit: expectedExit,
      environment: {'WATCH_RUN': '7', 'WAIT_SECONDS': '0'},
    );
    final posts = File('${tmp.path}/posts');
    return posts.existsSync() ? posts.readAsLinesSync().length : 0;
  }

  const failed = {'status': 'completed', 'conclusion': 'failure'};
  const running = {'status': 'in_progress'};
  const passed = {'status': 'completed', 'conclusion': 'success'};

  group('iOS retry', () {
    test('starts again a run on main that found no runner', () {
      expect(startedAgain(), ['7']);
    });

    test('starts again a run of an open pull request', () {
      expect(startedAgain(event: 'pull_request', branch: 'topic'), ['7']);
    });

    test('leaves a build that really failed', () {
      expect(startedAgain(messages: ['Process exited with code 1']), isEmpty);
    });

    test('leaves a run where only some jobs found no runner', () {
      expect(startedAgain(messages: [_noRunner, 'exit code 1']), isEmpty);
    });

    test('stops after three retries', () {
      expect(startedAgain(attempt: 3), ['7']);
      File('${tmp.path}/posts').deleteSync();
      expect(startedAgain(attempt: 4), isEmpty);
    });

    test('leaves an outdated commit', () {
      expect(startedAgain(headSha: 'def'), isEmpty);
      expect(startedAgain(event: 'pull_request', headSha: 'def'), isEmpty);
    });

    test('leaves v* tags: publishing stays manual', () {
      expect(startedAgain(branch: 'v1.2.0'), isEmpty);
    });

    test('a dry run starts nothing', () {
      expect(startedAgain(dryRun: true), isEmpty);
    });

    test('follows a failed run until it succeeds', () {
      expect(watched([failed, running, passed]), 1);
    });

    test('starts a followed run three times at most', () {
      expect(
        watched([
          for (var attempt = 1; attempt <= 4; attempt++)
            {...failed, 'run_attempt': attempt},
        ]),
        3,
      );
    });

    test('does not wait for a build that really failed', () {
      expect(watched([], message: 'Process exited with code 1'), 0);
      expect(File('${tmp.path}/looks').existsSync(), isFalse);
    });

    test('fails when GitHub refuses to start a followed run', () {
      File('${tmp.path}/refuse').createSync();
      expect(watched([failed], expectedExit: 1), 0);
    });

    test('the workflow follows failed iOS runs and calls the script', () {
      final workflow =
          File('.github/workflows/ios-retry.yml').readAsStringSync();
      expect(workflow, contains('workflows: [iOS]'));
      expect(workflow, contains("workflow_run.conclusion == 'failure'"));
      expect(workflow, contains('schedule:'));
      expect(workflow, contains('actions: write'));
      expect(workflow, contains('run: bash tools/rerun-ios-without-runner.sh'));
    });
  });
}
