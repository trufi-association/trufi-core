import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:graphql/client.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
    bool withProvider = true,
  }) => LiveRoutesController(
    provider: withProvider
        ? OtpVehiclePositionsProvider(endpoint: 'http://otp', link: link)
        : null,
    initiallyEnabled: initiallyEnabled,
    storage: SharedPreferencesStorage(),
    now: () => clock,
    pollInterval: _tick,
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

  group('switch off and availability', () {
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

    test('without provider the feature is unavailable and idle', () async {
      controller = build(withProvider: false);

      await controller.initialize();
      await Future<void>.delayed(_tick * 3);

      expect(controller.isAvailable, isFalse);
      expect(controller.liveRouteIds.value, isEmpty);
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
  _FakeLink(this.answer);

  final Object Function() answer;
  int requests = 0;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    requests++;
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
