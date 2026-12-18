import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/action_queue.dart';

void main() {
  test('an open that arrives while another runs waits instead of being dropped', () async {
    final queue = ActionQueue();
    final log = <String>[];
    final gate = Completer<void>();
    final first = queue.run(() async {
      log.add('open A start');
      await gate.future;
      log.add('open A end');
    });
    final second = queue.run(() async => log.add('open B'));
    expect(queue.busy, isTrue);
    gate.complete();
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(log, ['open A start', 'open A end', 'open B']);
    expect(queue.busy, isFalse);
  });

  test('latest wins: waiting opens are replaced by a newer open or close', () async {
    final queue = ActionQueue();
    final log = <String>[];
    final gate = Completer<void>();
    final running = queue.run(() async {
      await gate.future;
      log.add('A');
    });
    final b = queue.run(() async => log.add('B'));
    final c = queue.run(() async => log.add('C'));
    final close = queue.run(() async => log.add('close'));
    gate.complete();
    expect(await running, isTrue, reason: 'the running action always finishes');
    expect(await b, isFalse);
    expect(await c, isFalse);
    expect(await close, isTrue);
    expect(log, ['A', 'close']);
  });

  test('adding to the playlist is never replaced by another add', () async {
    final queue = ActionQueue();
    final log = <String>[];
    final gate = Completer<void>();
    final open = queue.run(() async {
      await gate.future;
      log.add('open');
    });
    final add1 = queue.run(() async => log.add('add 1'), replaces: false);
    final add2 = queue.run(() async => log.add('add 2'), replaces: false);
    gate.complete();
    expect(await Future.wait([open, add1, add2]), [true, true, true]);
    expect(log, ['open', 'add 1', 'add 2']);
  });

  test('an error reaches its caller and the queue keeps going', () async {
    final queue = ActionQueue();
    final log = <String>[];
    final failing = queue.run(() async => throw StateError('cannot open'));
    final next = queue.run(() async => log.add('next'), replaces: false);
    await expectLater(failing, throwsStateError);
    expect(await next, isTrue);
    expect(log, ['next']);
  });
}
