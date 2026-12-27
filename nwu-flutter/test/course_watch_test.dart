import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nwu_app/api/course_watch.dart';
import 'package:nwu_app/models.dart';

const vacancy = (used: 19, limit: 20);
const full = (used: 20, limit: 20);

CourseOperationResult reply(String status, {int? retry}) =>
    CourseOperationResult(success: status == 'ok', message: status, status: status, retryAfter: retry);

CourseWatch monitor({
  required Future<SeatUpdate> Function(List<int>) read,
  required Future<CourseOperationResult> Function(int) post,
  bool pre = false,
  void Function()? expired,
}) {
  final data = CourseSelectionData.fromJson({
    'canWatch': true, 'isPreElect': pre, 'profileId': '101',
    'selectedCourses': [{'id': 4}],
    'electableCourses': [
      for (int i = 1; i <= 4; i++)
        {'id': i, 'name': '示例课$i', 'electableType': 'self'},
    ],
  });
  final watch = CourseWatch(
    data: data, readSeats: (_, ids) => read(ids),
    submit: (_, id) => post(id), onExpired: expired ?? () => fail('unexpected logout'),
  );
  addTearDown(watch.dispose);
  watch.setInterval(5);
  for (final course in data.electableCourses) {
    watch.toggle(course);
  }
  return watch;
}

void main() {
  test('selection deadlines are read in China time', () {
    expect(selectionTime('2026-12-24 08:00'), DateTime.utc(2026,12,24));
    expect(selectionTime('2026年12月24日 09:00:05'), DateTime.utc(2026,12,24,1,0,5));
    expect(selectionTime('未公布'), isNull);
  });

  testWidgets('a manual stop cannot skip the school cooldown', (tester) async {
    var reads = 0;
    final watch = monitor(
      read: (_) async {
        reads++;
        return SeatUpdate(const {}, error: reply('limited', retry: 90));
      },
      post: (_) => throw StateError('unexpected post'),
    );
    watch.start();
    await tester.pump();
    watch.stop();
    watch.start();
    await tester.pump();
    expect(reads, 1);
    expect(watch.running, isFalse);
    expect(watch.status, contains('冷却中'));
  });

  testWidgets('stopping during the first submission records its reply and cancels the rest', (tester) async {
    final posts = <int>[];
    final replyPending = Completer<CourseOperationResult>();
    final watch = monitor(
      read: (_) async => const SeatUpdate({1:vacancy,2:vacancy,3:vacancy}),
      post: (id) {
        posts.add(id);
        return replyPending.future;
      },
    );
    watch.start();
    await tester.pump();
    watch.stop();
    watch.start();
    expect(watch.locked, isTrue);
    replyPending.complete(reply('ok'));
    await tester.pump(const Duration(seconds: 30));
    expect(posts, [1]);
    expect(watch.successes, {1});
    expect(watch.remaining, 2);
    expect(watch.locked, isFalse);
  });

  testWidgets('one read per round, each available lesson submitted once, no overlap', (tester) async {
    final reads = <List<int>>[];
    final posts = <int>[];
    final pending = Completer<SeatUpdate>();
    final watch = monitor(
      read: (ids) async {
        reads.add(ids);
        if (reads.length == 1) return pending.future;
        return const SeatUpdate({2: vacancy});
      },
      post: (id) async {
        posts.add(id);
        return reply(id == 3 ? 'failed' : 'ok');
      },
    );
    expect(watch.targets.keys, [1, 2, 3]);
    watch.start();
    await tester.pump(const Duration(seconds: 12));
    expect(reads, [[1,2,3]]);
    pending.complete(const SeatUpdate({1:vacancy,2:full,3:vacancy}));
    await tester.pump();
    expect(posts, [1,3]);
    await tester.pump(const Duration(seconds: 5));
    expect(posts, [1,3,2]);
    expect(reads.last, [2]);
    expect(watch.running, isFalse);
    expect(watch.successes, {1,2});
    expect(watch.data.selectedCourses.map((c) => c.id), [4,1,2]);
    expect(watch.results[3], 'failed');
    watch.start();
    await tester.pump(const Duration(minutes: 1));
    expect(posts.length, 3);
  });

  testWidgets('rate limits back off the entire queue, honour Retry-After, then stop', (tester) async {
    var reads = 0;
    final posts = <int>[];
    final watch = monitor(
      read: (_) async {
        reads++;
        return const SeatUpdate({1:vacancy,2:vacancy,3:full});
      },
      post: (id) async {
        posts.add(id);
        return reply('limited', retry: 15);
      },
    );
    watch.start();
    await tester.pump();
    for (final seconds in [15,20,40]) {
      final before = reads;
      await tester.pump(Duration(seconds: seconds - 1));
      expect(reads, before);
      await tester.pump(const Duration(seconds: 1));
      expect(reads, before + 1);
    }
    expect(posts, [1,1,1,1]);
    expect(watch.running, isFalse);
    expect(watch.status, contains('暂时不可用'));
    await tester.pump(const Duration(minutes: 3));
    expect(reads, 4);
  });

  testWidgets('stopping during a read suppresses the pending submission', (tester) async {
    final pending = Completer<SeatUpdate>();
    final watch = monitor(read: (_) => pending.future, post: (_) => throw StateError('unexpected post'));
    watch.start();
    watch.stop();
    pending.complete(const SeatUpdate({1:vacancy}));
    await tester.pump();
    expect(watch.busy, isFalse);
    expect(watch.nextCheck, isNull);
    expect(watch.status, '已停止蹲课');
  });

  testWidgets('pre-election and incomplete numbers cannot launch an enrolment', (tester) async {
    final pre = monitor(pre:true, read: (_) => throw StateError('unexpected read'), post: (_) => throw StateError('unexpected post'));
    pre.start();
    expect(pre.targets, isEmpty);
    final watch = monitor(
      read: (_) async => SeatUpdate.fromJson({'counts':{'1':{'lc':20},'2':{'sc':0,'lc':0}, '3':{'sc':-1,'lc':1}}}),
      post: (_) => throw StateError('invalid numbers'),
    );
    watch.start();
    await tester.pump();
    expect(watch.remaining, 3);
    expect(watch.status, contains('退避'));
    watch.stop();
  });

  testWidgets('an ambiguous POST is never replayed, even when resumed', (tester) async {
    final posts = <int>[];
    final watch = monitor(
      read: (_) async => const SeatUpdate({1:vacancy,2:vacancy,3:full}),
      post: (id) async {
        posts.add(id);
        if (id == 1) throw TimeoutException('lost response');
        return reply('ok');
      },
    );
    watch.start();
    await tester.pump();
    expect(watch.running, isFalse);
    expect(watch.results[1], contains('待核实'));
    watch.start();
    await tester.pump();
    watch.stop();
    expect(posts, [1,2]);
  });

  testWidgets('a vacancy race waits for a new count and an expired session stops the watch', (tester) async {
    int attempts = 0;
    bool expired = false;
    final watch = monitor(
      read: (_) async => const SeatUpdate({1:vacancy,2:full,3:full}),
      post: (_) async => reply(++attempts == 1 ? 'full' : 'expired'),
      expired: () => expired = true,
    );
    watch.start();
    await tester.pump();
    expect(watch.remaining, 3);
    await tester.pump(const Duration(seconds: 5));
    expect(expired, isTrue);
    expect(watch.running, isFalse);
    expect(attempts, 2);
  });
}
