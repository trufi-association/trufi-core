import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:graphql/client.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_transport_list/trufi_core_transport_list.dart';

/// The routes list polls the fleet only while the user can see it: not under
/// a route detail, not with the app in the background, and a refresh menu
/// does not count as leaving. Drives the real list screen.
const _interval = Duration(seconds: 10);

const _routes = [
  TransportRoute(
    id: 'a',
    code: '1:1180:0:01',
    name: '1180',
    shortName: '1180',
    longName: 'Ate - Callao',
    agencyName: 'Nueva America',
    directionId: 0,
  ),
];

class _FakeDataProvider extends TransportListDataProvider {
  @override
  Future<void> load() async {
    state = state.copyWith(
      routes: _routes,
      filteredRoutes: _routes,
      isLoading: false,
    );
  }

  @override
  Future<void> refresh() => load();

  @override
  Future<TransportRouteDetails?> getRouteDetails(String code) async => null;
}

class _FakeRoutingEngine extends IRoutingProvider {
  _FakeRoutingEngine(this._vehicles);

  final OtpVehiclePositionsProvider _vehicles;

  @override
  OtpVehiclePositionsProvider get realtimeVehiclesProvider => _vehicles;

  @override
  String get id => 'fake-routing';
  @override
  String get name => 'Fake routing';
  @override
  String get description => 'Fake routing';
  @override
  bool get supportsTransitRoutes => true;
  @override
  bool get requiresInternet => false;

  @override
  Future<Plan> fetchPlan({
    required RoutingLocation from,
    required RoutingLocation to,
    int numItineraries = 5,
    String? locale,
    required DateTime dateTime,
    bool arriveBy = false,
  }) => throw UnimplementedError();

  @override
  Future<List<TransitRoute>> fetchTransitRoutes() async => const [];

  @override
  Future<TransitRoute?> fetchTransitRouteById(String id) async => null;
}

class _FakeLink extends Link {
  int requests = 0;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    requests++;
    yield Response(
      response: const <String, dynamic>{},
      data: {
        'routes': [
          {
            'gtfsId': '1:1180',
            'patterns': [
              {
                'code': '1:1180:0:01',
                'vehiclePositions': [
                  {'vehicleId': 'bus', 'lat': -12.0464, 'lon': -77.0428},
                ],
              },
            ],
          },
        ],
      },
    );
  }
}

Future<_FakeLink> _pumpList(
  WidgetTester tester, {
  required bool initiallyEnabled,
}) async {
  final link = _FakeLink();
  final manager = RoutingEngineManager(
    engines: [
      _FakeRoutingEngine(
        OtpVehiclePositionsProvider(
          endpoint: 'http://otp',
          link: link,
          pollInterval: _interval,
        ),
      ),
    ],
  );
  final screen = TransportListTrufiScreen(
    dataProviderBuilder: (_) => _FakeDataProvider(),
    liveBuses: true,
    liveBusesInitiallyEnabled: initiallyEnabled,
  );
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<RoutingEngineManager>.value(
      value: manager,
      child: MaterialApp(
        localizationsDelegates:
            TransportListLocalizations.localizationsDelegates,
        supportedLocales: TransportListLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(body: Builder(builder: screen.builder)),
      ),
    ),
  );
  await _settle(tester);
  return link;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _setLifecycle(WidgetTester tester, AppLifecycleState to) async {
  final path = to == AppLifecycleState.resumed
      ? [AppLifecycleState.hidden, AppLifecycleState.inactive, to]
      : [AppLifecycleState.inactive, AppLifecycleState.hidden, to];
  for (final state in path) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('turning the switch on inside the open menu shows badges at '
      'once', (tester) async {
    final link = await _pumpList(tester, initiallyEnabled: false);
    expect(link.requests, 0);
    await tester.tap(find.byIcon(Icons.refresh_rounded));
    await _settle(tester);

    await tester.tap(find.byType(Switch));
    await _settle(tester);

    expect(link.requests, 1);
    expect(find.text('live'), findsOneWidget);
  });

  testWidgets('a poll skipped under a detail runs as soon as the list is '
      'back', (tester) async {
    final link = await _pumpList(tester, initiallyEnabled: true);
    expect(link.requests, 1);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));

    unawaited(
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(_interval * 2);
    expect(link.requests, 1, reason: 'no fleet request under the detail');

    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(link.requests, 2);
  });

  testWidgets('with the app in the background there is no request, and one '
      'on resume', (tester) async {
    final link = await _pumpList(tester, initiallyEnabled: true);
    expect(link.requests, 1);

    await _setLifecycle(tester, AppLifecycleState.paused);
    await tester.pump(_interval * 3);
    expect(link.requests, 1);

    await _setLifecycle(tester, AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 100));

    expect(link.requests, 2);
  });
}
