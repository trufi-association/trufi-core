import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:trufi_core_routing/src/services/vehicle_positions_service.dart';

/// trufi-lima#29: a stop() issued while the first fetch of start() is in
/// flight must leave no poller behind, and a second start() must not add one.
void main() {
  const pollInterval = Duration(milliseconds: 20);
  const settle = Duration(milliseconds: 100);

  late _GatedLink link;
  late OtpVehiclePositionsProvider provider;

  setUp(() {
    link = _GatedLink();
    provider = OtpVehiclePositionsProvider(
      endpoint: 'http://otp',
      pollInterval: pollInterval,
      link: link,
    );
  });

  tearDown(() async {
    provider.stop();
    link.releaseFirst();
  });

  test('stop during the first fetch leaves no poller running', () async {
    final started = provider.start();
    await link.firstRequestArrived;

    provider.stop();
    link.releaseFirst();
    await started;
    final requestsAfterFirst = link.requestCount;
    await Future<void>.delayed(settle);

    expect(provider.isRunning, isFalse);
    expect(link.requestCount, requestsAfterFirst);
  });

  test('a normal start then stop ends with no poller', () async {
    link.releaseFirst();
    await provider.start();
    expect(provider.isRunning, isTrue);

    provider.stop();
    final requestsAtStop = link.requestCount;
    await Future<void>.delayed(settle);

    expect(provider.isRunning, isFalse);
    expect(link.requestCount, requestsAtStop);
  });

  test('a second start during the first fetch adds no second poller', () async {
    final first = provider.start();
    await link.firstRequestArrived;
    final second = provider.start();

    link.releaseFirst();
    await Future.wait([first, second]);
    final requestsAfterFirst = link.requestCount;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    provider.stop();
    final polled = link.requestCount - requestsAfterFirst;

    // One poller over 200 ms at 20 ms: about 10 ticks; two would be about 20.
    expect(polled, inInclusiveRange(1, 14));
  });
}

/// Answers the first request only once [releaseFirst] is called, every later
/// one at once.
class _GatedLink extends Link {
  final _gate = Completer<void>();
  final _arrived = Completer<void>();
  var requestCount = 0;

  Future<void> get firstRequestArrived => _arrived.future;

  void releaseFirst() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    requestCount++;
    if (!_arrived.isCompleted) {
      _arrived.complete();
      await _gate.future;
    }
    yield Response(
      response: const <String, dynamic>{},
      data: const {'routes': <Object?>[]},
    );
  }
}
