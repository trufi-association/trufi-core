import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:graphql/client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_transport_list/src/live/live_routes_controller.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';

const _tick = Duration(milliseconds: 20);

void main() {
  final clock = DateTime.now().toUtc();

  Map<String, dynamic> vehicle(String id, {Duration? age}) => {
    'vehicleId': id,
    'lat': -12.0464,
    'lon': -77.0428,
    if (age != null) 'lastUpdate': clock.subtract(age).toIso8601String(),
  };

  Map<String, dynamic> fleet(Map<String, List<Map<String, dynamic>>> byRoute) =>
      {
        'routes': [
          for (final entry in byRoute.entries)
            {
              'gtfsId': entry.key,
              'patterns': [
                {'code': '${entry.key}:0:01', 'vehiclePositions': entry.value},
              ],
            },
        ],
      };

  late _FakeLink link;
  late LiveRoutesController controller;

  LiveRoutesController build({
    bool initiallyEnabled = true,
    bool Function()? isVisible,
    StorageService? storage,
    Duration pollInterval = _tick,
  }) => LiveRoutesController(
    provider: OtpVehiclePositionsProvider(endpoint: 'http://otp', link: link),
    initiallyEnabled: initiallyEnabled,
    storage: storage ?? SharedPreferencesStorage(),
    now: () => clock,
    pollInterval: pollInterval,
    isVisible: isVisible,
  );

  var disposedByTest = false;

  setUp(() {
    disposedByTest = false;
    SharedPreferences.setMockInitialValues({});
    link = _FakeLink(() => fleet({}));
  });

  tearDown(() {
    if (!disposedByTest) controller.dispose();
  });

  group('stored switch', () {
    for (final initiallyEnabled in [true, false]) {
      test(
        'first run with initiallyEnabled=$initiallyEnabled uses it',
        () async {
          controller = build(initiallyEnabled: initiallyEnabled);

          await controller.initialize();

          expect(controller.enabled.value, initiallyEnabled);
        },
      );
    }

    test('a stored value wins over the default', () async {
      SharedPreferences.setMockInitialValues({
        LiveRoutesController.storageKey: false,
      });
      controller = build(initiallyEnabled: true);

      await controller.initialize();

      expect(controller.enabled.value, isFalse);
    });

    test('setEnabled is restored by a new controller', () async {
      controller = build(initiallyEnabled: true);
      await controller.initialize();
      await controller.setEnabled(false);
      controller.dispose();

      controller = build(initiallyEnabled: true);
      await controller.initialize();

      expect(controller.enabled.value, isFalse);
    });
  });

  group('live routes', () {
    test('a fresh vehicle counts, a stale-only route does not', () async {
      link = _FakeLink(
        () => fleet({
          '1:1180': [vehicle('a', age: const Duration(minutes: 2))],
          '1:1181': [vehicle('b', age: const Duration(minutes: 10))],
        }),
      );
      controller = build();

      await controller.initialize();
      await _until(() => controller.liveRouteIds.value.isNotEmpty);

      expect(controller.hasLiveRoute('1:1180'), isTrue);
      expect(controller.hasLiveRoute('1:1181'), isFalse);
    });

    test('a vehicle without timestamp counts as fresh', () async {
      link = _FakeLink(
        () => fleet({
          '1:1180': [vehicle('a')],
        }),
      );
      controller = build();

      await controller.initialize();
      await _until(() => controller.liveRouteIds.value.isNotEmpty);

      expect(controller.hasLiveRoute('1:1180'), isTrue);
    });

    test('ids are matched with and without the feed prefix', () async {
      link = _FakeLink(
        () => fleet({
          '1:1180': [vehicle('a', age: const Duration(minutes: 1))],
        }),
      );
      controller = build();

      await controller.initialize();
      await _until(() => controller.liveRouteIds.value.isNotEmpty);

      expect(controller.hasLiveRoute('1180'), isTrue);
      expect(controller.hasLiveRoute('1:1180'), isTrue);
    });

    test('an empty fleet leaves the switch on and the set empty', () async {
      controller = build();

      await controller.initialize();
      await _until(() => link.requests > 1);

      expect(controller.enabled.value, isTrue);
      expect(controller.liveRouteIds.value, isEmpty);
    });
  });

  group('switch off', () {
    test('turning off empties the set and stops requests', () async {
      link = _FakeLink(
        () => fleet({
          '1:1180': [vehicle('a', age: const Duration(minutes: 1))],
        }),
      );
      controller = build();
      await controller.initialize();
      await _until(() => controller.liveRouteIds.value.isNotEmpty);

      await controller.setEnabled(false);
      await Future<void>.delayed(_tick * 3);
      final requestsWhenOff = link.requests;
      await Future<void>.delayed(_tick * 5);

      expect(controller.liveRouteIds.value, isEmpty);
      expect(link.requests, requestsWhenOff);
    });

    test('never requests while initially off', () async {
      controller = build(initiallyEnabled: false);

      await controller.initialize();
      await Future<void>.delayed(_tick * 5);

      expect(link.requests, 0);
    });

    test('no request reaches the link after dispose', () async {
      controller = build();
      await controller.initialize();
      await _until(() => link.requests > 0);

      controller.dispose();
      disposedByTest = true;
      await Future<void>.delayed(_tick * 3);
      final requestsAtDispose = link.requests;
      await Future<void>.delayed(_tick * 5);

      expect(link.requests, requestsAtDispose);
    });
  });

  group('visibility', () {
    test('no request while hidden, requests again once visible', () async {
      var isVisible = false;
      controller = build(isVisible: () => isVisible);

      await controller.initialize();
      await Future<void>.delayed(_tick * 5);
      expect(link.requests, 0);

      isVisible = true;
      await _until(() => link.requests > 0);

      isVisible = false;
      await Future<void>.delayed(_tick * 2);
      final requestsWhenHidden = link.requests;
      await Future<void>.delayed(_tick * 5);
      expect(link.requests, requestsWhenHidden);
    });
  });

  group('visibility changes', () {
    const longInterval = Duration(hours: 1);

    test('turning the switch on fetches at once while hidden', () async {
      controller = build(
        initiallyEnabled: false,
        isVisible: () => false,
        pollInterval: longInterval,
      );
      await controller.initialize();

      await controller.setEnabled(true);
      await _until(() => link.requests == 1);

      expect(link.requests, 1);
    });

    test('a poll skipped while hidden runs when told it is visible', () async {
      var isVisible = false;
      controller = build(
        isVisible: () => isVisible,
        pollInterval: longInterval,
      );
      await controller.initialize();
      expect(link.requests, 0);

      isVisible = true;
      controller.resumePendingPoll();
      await _until(() => link.requests == 1);

      expect(link.requests, 1);
    });

    test('resuming while still hidden makes no request', () async {
      controller = build(isVisible: () => false, pollInterval: longInterval);
      await controller.initialize();

      controller.resumePendingPoll();
      await Future<void>.delayed(_tick * 3);

      expect(link.requests, 0);
    });

    test('without a skipped poll, resuming makes no request', () async {
      controller = build(pollInterval: longInterval);
      await controller.initialize();
      await _until(() => link.requests == 1);

      controller.resumePendingPoll();
      await Future<void>.delayed(_tick * 3);

      expect(link.requests, 1);
    });

    test('switching off forgets the skipped poll', () async {
      var isVisible = false;
      controller = build(
        isVisible: () => isVisible,
        pollInterval: longInterval,
      );
      await controller.initialize();
      await controller.setEnabled(false);

      isVisible = true;
      controller.resumePendingPoll();
      await Future<void>.delayed(_tick * 3);

      expect(link.requests, 0);
    });
  });

  group('dispose and storage failures', () {
    test(
      'disposing before initialize ends leaves no timer or request',
      () async {
        controller = build();

        final initializing = controller.initialize();
        controller.dispose();
        disposedByTest = true;
        await initializing;
        await Future<void>.delayed(_tick * 5);

        expect(link.requests, 0);
      },
    );

    test('setEnabled after dispose does nothing', () async {
      controller = build(initiallyEnabled: false);
      controller.dispose();
      disposedByTest = true;

      await controller.setEnabled(true);
      await Future<void>.delayed(_tick * 3);

      expect(link.requests, 0);
    });

    test('a failing storage keeps the default on initialize', () async {
      controller = build(storage: _ThrowingStorage());

      await controller.initialize();

      expect(controller.enabled.value, isTrue);
    });

    test('a failing storage still applies setEnabled', () async {
      controller = build(storage: _ThrowingStorage());

      await controller.setEnabled(false);

      expect(controller.enabled.value, isFalse);
    });
  });

  group('switching off and on during a request', () {
    test('one request at a time, badges right after it completes', () async {
      final gate = Completer<void>();
      var concurrent = 0;
      var maxConcurrent = 0;
      link = _FakeLink(
        () => fleet({
          '1:1180': [vehicle('a', age: const Duration(minutes: 1))],
        }),
        beforeAnswer: () async {
          concurrent++;
          if (concurrent > maxConcurrent) maxConcurrent = concurrent;
          if (!gate.isCompleted) await gate.future;
          concurrent--;
        },
      );
      controller = build();
      await controller.initialize();
      await _until(() => link.requests == 1);

      await controller.setEnabled(false);
      await controller.setEnabled(true);
      await Future<void>.delayed(_tick * 2);
      gate.complete();
      await _until(() => controller.liveRouteIds.value.isNotEmpty);

      expect(maxConcurrent, 1);
      expect(controller.hasLiveRoute('1180'), isTrue);
    });
  });

  group('failing requests', () {
    final liveFleet = fleet({
      '1:1180': [vehicle('a', age: const Duration(minutes: 1))],
    });

    for (final failure in <String, Object Function()>{
      'a link that throws': () => throw StateError('offline'),
      'a GraphQL error': () => <GraphQLError>[GraphQLError(message: 'boom')],
    }.entries) {
      test('${failure.key} empties the set and it recovers later', () async {
        var failing = false;
        link = _FakeLink(() => failing ? failure.value() : liveFleet);
        controller = build();
        await controller.initialize();
        await _until(() => controller.liveRouteIds.value.isNotEmpty);

        failing = true;
        await _until(() => controller.liveRouteIds.value.isEmpty);
        failing = false;
        await _until(() => controller.liveRouteIds.value.isNotEmpty);

        expect(controller.hasLiveRoute('1180'), isTrue);
      });
    }
  });
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('condition not met in 3 s');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Answers each request with what [answer] returns: a data map, a list of
/// [GraphQLError]s, or throws.
class _FakeLink extends Link {
  _FakeLink(this.answer, {this.beforeAnswer});

  final Object Function() answer;
  final Future<void> Function()? beforeAnswer;
  int requests = 0;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    requests++;
    await beforeAnswer?.call();
    final result = answer();
    if (result is List<GraphQLError>) {
      yield Response(response: const <String, dynamic>{}, errors: result);
    } else {
      yield Response(
        response: const <String, dynamic>{},
        data: result as Map<String, dynamic>,
      );
    }
  }
}

/// A storage whose every operation fails.
class _ThrowingStorage implements StorageService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('storage down');
}
