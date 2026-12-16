import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:trufi_core_routing/src/services/vehicle_positions_service.dart';

/// trufi-lima#29: a stop() issued while the first fetch of start() is in
/// flight must leave no poller behind, and a second start() must not add one.
/// Runs under the test binding's fake clock: `pump` elapses the poll timers.
void main() {
  const pollInterval = Duration(seconds: 10);
  const ticks = 10;

  late _GatedLink link;
  late OtpVehiclePositionsProvider provider;

  // Built inside each test body, so its futures and timers live in the
  // test's fake-time zone.
  void arrange() {
    link = _GatedLink();
    provider = OtpVehiclePositionsProvider(
      endpoint: 'http://otp',
      pollInterval: pollInterval,
      link: link,
    );
  }

  testWidgets('stop during the first fetch leaves no poller running', (
    tester,
  ) async {
    arrange();
    unawaited(provider.start());
    await tester.pump(const Duration(seconds: 1));
    expect(link.requestCount, 1);

    provider.stop();
    link.releaseFirst();
    await tester.pump(pollInterval * ticks);

    expect(provider.isRunning, isFalse);
    expect(link.requestCount, 1);
  });

  testWidgets('a normal start then stop ends with no poller', (tester) async {
    arrange();
    link.releaseFirst();
    unawaited(provider.start());
    await tester.pump(const Duration(seconds: 1));
    expect(provider.isRunning, isTrue);
    expect(link.requestCount, 1);

    provider.stop();
    await tester.pump(pollInterval * ticks);

    expect(provider.isRunning, isFalse);
    expect(link.requestCount, 1);
  });

  testWidgets('a second start during the first fetch adds no second poller', (
    tester,
  ) async {
    arrange();
    unawaited(provider.start());
    await tester.pump(const Duration(seconds: 1));
    unawaited(provider.start());

    link.releaseFirst();
    await tester.pump(const Duration(seconds: 1));
    expect(link.requestCount, 1);

    await tester.pump(pollInterval * ticks);
    provider.stop();

    // One poller: exactly one request per elapsed interval; two would double.
    expect(link.requestCount, 1 + ticks);
  });
}

/// Answers the first request only once [releaseFirst] is called, every later
/// one at once.
class _GatedLink extends Link {
  final _gate = Completer<void>();
  var requestCount = 0;

  void releaseFirst() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    requestCount++;
    if (requestCount == 1) await _gate.future;
    yield Response(
      response: const <String, dynamic>{},
      data: const {'routes': <Object?>[]},
    );
  }
}
