import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:graphql/client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_transport_list/src/live/live_routes_controller.dart';
import 'package:trufi_core_transport_list/trufi_core_transport_list.dart';

const _tick = Duration(milliseconds: 20);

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
  TransportRoute(
    id: 'b',
    code: '1:1180:1:01',
    name: '1180',
    shortName: '1180',
    longName: 'Ate - Callao',
    agencyName: 'Nueva America',
    directionId: 1,
  ),
  TransportRoute(
    id: 'c',
    code: '1:1132SX:0:01',
    name: '1132SX',
    shortName: '1132SX',
    longName: 'Aeropuerto - Plaza San Martin',
    agencyName: 'AEMUS',
    directionId: 0,
  ),
  TransportRoute(
    id: 'd',
    code: 'A1',
    name: 'A1',
    shortName: 'A1',
    longName: 'Without gtfs id',
    agencyName: 'Other',
  ),
];

/// A provider that counts refreshes and can hold one open to look at the
/// loading state.
class _FakeProvider extends TransportListDataProvider {
  int refreshCalls = 0;
  Completer<void>? holdRefresh;

  @override
  Future<void> load() async {
    state = state.copyWith(
      routes: _routes,
      filteredRoutes: _routes,
      isLoading: false,
    );
  }

  @override
  Future<void> refresh() async {
    refreshCalls++;
    final hold = holdRefresh;
    if (hold != null) {
      state = state.copyWith(isLoading: true);
      notifySafe();
      await hold.future;
    }
    await load();
  }

  @override
  Future<TransportRouteDetails?> getRouteDetails(String code) async => null;
}

void main() {
  final clock = DateTime.now().toUtc();

  Map<String, dynamic> fleet(Set<String> routesWithBuses) => {
    'routes': [
      for (final routeId in routesWithBuses)
        {
          'gtfsId': routeId,
          'patterns': [
            {
              'code': '$routeId:0:01',
              'vehiclePositions': [
                {
                  'vehicleId': 'bus-$routeId',
                  'lat': -12.0464,
                  'lon': -77.0428,
                  'lastUpdate': clock
                      .subtract(const Duration(minutes: 1))
                      .toIso8601String(),
                },
              ],
            },
          ],
        },
    ],
  };

  late _FakeProvider provider;
  late _FakeLink link;
  LiveRoutesController? controller;

  LiveRoutesController buildController({bool initiallyEnabled = true}) =>
      LiveRoutesController(
        provider: OtpVehiclePositionsProvider(
          endpoint: 'http://otp',
          link: link,
        ),
        initiallyEnabled: initiallyEnabled,
        now: () => clock,
        pollInterval: _tick,
      );

  Future<void> pumpList(
    WidgetTester tester, {
    LiveRoutesController? liveRoutes,
    Size size = const Size(400, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    controller = liveRoutes;
    unawaited(liveRoutes?.initialize());
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates:
            TransportListLocalizations.localizationsDelegates,
        supportedLocales: TransportListLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: TransportListContent(
            dataProvider: provider,
            onRouteTap: (_) {},
            liveRoutes: liveRoutes,
          ),
        ),
      ),
    );
    await _settle(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    controller?.dispose();
    controller = null;
  }

  Finder refreshButton() => find.byIcon(Icons.refresh_rounded);
  Finder menuEntry(String label) => find.text(label);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    provider = _FakeProvider();
    link = _FakeLink(() => fleet({}));
  });

  group('feature off (default)', () {
    testWidgets('the refresh button refreshes directly, without a menu', (
      tester,
    ) async {
      await pumpList(tester);

      await tester.tap(refreshButton());
      await _settle(tester);

      expect(provider.refreshCalls, 1);
      expect(find.text('Live buses'), findsNothing);
      expect(find.text('Live'), findsNothing);
      expect(find.text('live'), findsNothing);
    });
  });

  group('refresh menu', () {
    testWidgets('opens with refresh and the live buses switch', (tester) async {
      await pumpList(tester, liveRoutes: buildController());

      await tester.tap(refreshButton());
      await _settle(tester);

      expect(menuEntry('Refresh routes'), findsOneWidget);
      expect(menuEntry('Live buses'), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
      expect(provider.refreshCalls, 0);
      await unmount(tester);
    });

    testWidgets('Refresh routes refreshes once and keeps search and filter', (
      tester,
    ) async {
      await pumpList(tester, liveRoutes: buildController());
      await tester.enterText(find.byType(TextField), '1180');
      await _settle(tester);
      expect(find.byType(TransportTile), findsNWidgets(2));

      await tester.tap(refreshButton());
      await _settle(tester);
      await tester.tap(menuEntry('Refresh routes'));
      await _settle(tester);

      expect(provider.refreshCalls, 1);
      expect(find.widgetWithText(TextField, '1180'), findsOneWidget);
      expect(find.byType(TransportTile), findsNWidgets(2));
      await unmount(tester);
    });

    testWidgets('the switch turns live buses off and on in the controller', (
      tester,
    ) async {
      final live = buildController();
      await pumpList(tester, liveRoutes: live);
      await tester.tap(refreshButton());
      await _settle(tester);

      await tester.tap(find.byType(Switch));
      await _settle(tester);
      expect(live.enabled.value, isFalse);

      await tester.tap(find.byType(Switch));
      await _settle(tester);
      expect(live.enabled.value, isTrue);
      await unmount(tester);
    });

    testWidgets('opens while loading, with Refresh routes disabled', (
      tester,
    ) async {
      provider.holdRefresh = Completer<void>();
      await pumpList(tester, liveRoutes: buildController());
      unawaited(provider.refresh());
      await _settle(tester);
      expect(provider.refreshCalls, 1);

      await tester.tap(find.byType(CircularProgressIndicator));
      await _settle(tester);
      await tester.tap(menuEntry('Refresh routes'));
      await _settle(tester);

      expect(menuEntry('Live buses'), findsOneWidget);
      expect(provider.refreshCalls, 1);
      provider.holdRefresh!.complete();
      await _settle(tester);
      await unmount(tester);
    });
  });

  group('chip and badges', () {
    testWidgets('on: the chip shows and routes with buses carry the badge', (
      tester,
    ) async {
      link = _FakeLink(() => fleet({'1:1180'}));
      await pumpList(tester, liveRoutes: buildController());

      expect(find.text('Live'), findsOneWidget);
      expect(find.text('live'), findsNWidgets(2));
      await unmount(tester);
    });

    testWidgets('both directions of a route carry the badge', (tester) async {
      link = _FakeLink(() => fleet({'1:1180'}));
      await pumpList(tester, liveRoutes: buildController());

      for (final id in ['a', 'b']) {
        final tile = find.byWidgetPredicate(
          (widget) => widget is TransportTile && widget.route.id == id,
        );
        expect(tester.widget<TransportTile>(tile).isLive, isTrue);
      }
      await unmount(tester);
    });

    testWidgets('routes without buses or without gtfs id show no badge', (
      tester,
    ) async {
      link = _FakeLink(() => fleet({'1:1180'}));
      await pumpList(tester, liveRoutes: buildController());

      for (final id in ['c', 'd']) {
        final tile = find.byWidgetPredicate(
          (widget) => widget is TransportTile && widget.route.id == id,
        );
        expect(tester.widget<TransportTile>(tile).isLive, isFalse);
      }
      await unmount(tester);
    });

    testWidgets('an empty fleet keeps the chip and shows no badge', (
      tester,
    ) async {
      await pumpList(tester, liveRoutes: buildController());

      expect(find.text('Live'), findsOneWidget);
      expect(find.text('live'), findsNothing);
      await unmount(tester);
    });

    testWidgets('off: no chip and no badge even when buses report', (
      tester,
    ) async {
      link = _FakeLink(() => fleet({'1:1180'}));
      await pumpList(
        tester,
        liveRoutes: buildController(initiallyEnabled: false),
      );

      expect(find.text('Live'), findsNothing);
      expect(find.text('live'), findsNothing);
      expect(link.requests, 0);
      await unmount(tester);
    });

    testWidgets('switching off removes the chip and the badges', (
      tester,
    ) async {
      link = _FakeLink(() => fleet({'1:1180'}));
      final live = buildController();
      await pumpList(tester, liveRoutes: live);
      expect(find.text('live'), findsNWidgets(2));

      await live.setEnabled(false);
      await _settle(tester);

      expect(find.text('Live'), findsNothing);
      expect(find.text('live'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a failing server keeps the list, with no badge or error', (
      tester,
    ) async {
      link = _FakeLink(() => throw StateError('offline'));
      await pumpList(tester, liveRoutes: buildController());

      expect(tester.takeException(), isNull);
      expect(find.byType(TransportTile), findsNWidgets(_routes.length));
      expect(find.text('live'), findsNothing);
      expect(find.text('Live'), findsOneWidget);
      await unmount(tester);
    });
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Answers each request with what [answer] returns, or throws.
class _FakeLink extends Link {
  _FakeLink(this.answer);

  final Map<String, dynamic> Function() answer;
  int requests = 0;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    requests++;
    yield Response(response: const <String, dynamic>{}, data: answer());
  }
}
