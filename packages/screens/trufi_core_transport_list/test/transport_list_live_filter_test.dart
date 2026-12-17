import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:graphql/client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_transport_list/src/widgets/live_chip.dart';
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
    id: 'e',
    code: '1:1190:0:01',
    name: '1190',
    shortName: '1190',
    longName: 'Ate - Miraflores',
    agencyName: 'Nueva America',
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

/// A provider that counts refreshes.
class _FakeProvider extends TransportListDataProvider {
  int refreshCalls = 0;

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
  late Set<String> routesWithBuses;
  LiveRoutesController? controller;

  LiveRoutesController buildController() => LiveRoutesController(
    provider: OtpVehiclePositionsProvider(endpoint: 'http://otp', link: link),
    initiallyEnabled: true,
    now: () => clock,
    pollInterval: _tick,
  );

  Future<LiveRoutesController> pumpList(WidgetTester tester) async {
    final liveRoutes = buildController();
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    controller = liveRoutes;
    unawaited(liveRoutes.initialize());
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
    return liveRoutes;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    controller?.dispose();
    controller = null;
  }

  Finder chip() => find.byType(LiveChip);
  bool chipSelected(WidgetTester tester) =>
      tester.widget<LiveChip>(chip()).selected;

  Future<void> tapChip(WidgetTester tester) async {
    await tester.tap(find.text('Live'));
    await _settle(tester);
  }

  Set<String> shownIds(WidgetTester tester) => {
    for (final tile in tester.widgetList<TransportTile>(
      find.byType(TransportTile),
    ))
      tile.route.id,
  };

  final emptyTitle = find.text('No routes with live buses right now');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    provider = _FakeProvider();
    routesWithBuses = {'1:1180'};
    link = _FakeLink(() => fleet(routesWithBuses));
  });

  testWidgets('selecting the chip shows only the routes with buses', (
    tester,
  ) async {
    await pumpList(tester);
    expect(shownIds(tester), {'a', 'b', 'c', 'd', 'e'});

    await tapChip(tester);

    expect(shownIds(tester), {'a', 'b'});
    expect(chipSelected(tester), isTrue);
    await unmount(tester);
  });

  testWidgets('tapping the chip again restores the full list', (tester) async {
    await pumpList(tester);
    await tapChip(tester);

    await tapChip(tester);

    expect(shownIds(tester), {'a', 'b', 'c', 'd', 'e'});
    expect(chipSelected(tester), isFalse);
    await unmount(tester);
  });

  testWidgets('the count and the operator header follow the filter', (
    tester,
  ) async {
    await pumpList(tester);
    expect(find.text('5 routes'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);

    await tapChip(tester);

    expect(find.text('2 routes'), findsOneWidget);
    expect(find.text('Nueva America'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsNothing);
    expect(find.text('AEMUS'), findsNothing);
    expect(find.text('Other'), findsNothing);
    await unmount(tester);
  });

  testWidgets('search inside the filter keeps only the live matches', (
    tester,
  ) async {
    await pumpList(tester);
    await tapChip(tester);

    await tester.enterText(find.byType(TextField), '1180');
    await _settle(tester);

    expect(shownIds(tester), {'a', 'b'});
    expect(find.text('2 routes'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a search matching other routes keeps only the live ones', (
    tester,
  ) async {
    await pumpList(tester);
    await tapChip(tester);

    await tester.enterText(find.byType(TextField), '11');
    await _settle(tester);

    expect(shownIds(tester), {'a', 'b'});
    expect(find.text('2 routes'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('pull to refresh keeps the filter', (tester) async {
    await pumpList(tester);
    await tapChip(tester);

    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await _settle(tester);
    await _settle(tester);

    expect(provider.refreshCalls, 1);
    expect(shownIds(tester), {'a', 'b'});
    expect(chipSelected(tester), isTrue);
    await unmount(tester);
  });

  testWidgets('a search without live matches shows the live empty state', (
    tester,
  ) async {
    await pumpList(tester);
    await tapChip(tester);

    await tester.enterText(find.byType(TextField), '1132');
    await _settle(tester);

    expect(emptyTitle, findsOneWidget);
    expect(find.text('No routes found'), findsNothing);
    expect(find.text('Try a different search term'), findsNothing);
    expect(chipSelected(tester), isTrue);
    await unmount(tester);
  });

  testWidgets('clearing the search keeps the filter', (tester) async {
    await pumpList(tester);
    await tapChip(tester);
    await tester.enterText(find.byType(TextField), '1132');
    await _settle(tester);

    await tester.enterText(find.byType(TextField), '');
    await _settle(tester);

    expect(shownIds(tester), {'a', 'b'});
    expect(chipSelected(tester), isTrue);
    await unmount(tester);
  });

  testWidgets('switching live buses off clears the filter and the chip', (
    tester,
  ) async {
    final live = await pumpList(tester);
    await tapChip(tester);

    await live.setEnabled(false);
    await _settle(tester);

    expect(chip(), findsNothing);
    expect(shownIds(tester), {'a', 'b', 'c', 'd', 'e'});
    expect(find.text('5 routes'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('switching live buses on again brings the chip back unselected', (
    tester,
  ) async {
    final live = await pumpList(tester);
    await tapChip(tester);
    await live.setEnabled(false);
    await _settle(tester);

    await live.setEnabled(true);
    await _settle(tester);

    expect(chip(), findsOneWidget);
    expect(chipSelected(tester), isFalse);
    expect(shownIds(tester), {'a', 'b', 'c', 'd', 'e'});
    await unmount(tester);
  });

  testWidgets('an empty fleet shows the live empty state, chip removable', (
    tester,
  ) async {
    routesWithBuses = {};
    await pumpList(tester);

    await tapChip(tester);

    expect(emptyTitle, findsOneWidget);
    expect(find.text('No routes found'), findsNothing);
    expect(find.text('0 routes'), findsOneWidget);
    expect(chipSelected(tester), isTrue);

    await tapChip(tester);

    expect(emptyTitle, findsNothing);
    expect(shownIds(tester), {'a', 'b', 'c', 'd', 'e'});
    await unmount(tester);
  });

  testWidgets('a failing server shows the live empty state, chip removable', (
    tester,
  ) async {
    link = _FakeLink(() => throw StateError('offline'));
    await pumpList(tester);

    await tapChip(tester);

    expect(tester.takeException(), isNull);
    expect(emptyTitle, findsOneWidget);
    expect(chipSelected(tester), isTrue);

    await tapChip(tester);

    expect(shownIds(tester), {'a', 'b', 'c', 'd', 'e'});
    await unmount(tester);
  });

  testWidgets('a route without gtfs id never shows under the filter', (
    tester,
  ) async {
    routesWithBuses = {'1:1180', '1:1132SX', 'A1'};
    await pumpList(tester);

    await tapChip(tester);

    expect(shownIds(tester), {'a', 'b', 'c'});
    await unmount(tester);
  });

  testWidgets('a fleet that changes between polls updates the list', (
    tester,
  ) async {
    await pumpList(tester);
    await tapChip(tester);
    expect(shownIds(tester), {'a', 'b'});

    routesWithBuses = {'1:1132SX'};
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(shownIds(tester), {'c'});
    expect(find.text('1 route'), findsOneWidget);

    routesWithBuses = {};
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(emptyTitle, findsOneWidget);
    expect(chipSelected(tester), isTrue);
    await unmount(tester);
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

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    yield Response(response: const <String, dynamic>{}, data: answer());
  }
}
