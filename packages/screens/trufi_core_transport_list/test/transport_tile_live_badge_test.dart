import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_transport_list/trufi_core_transport_list.dart';

const _longName = 'Ensenada (Puente Piedra) – Villa El Salvador';
const _direction = 'Ensenada → Villa El Salvador';

const _route = TransportRoute(
  id: '1185:0',
  code: '1:1185:0:01',
  name: '1185',
  shortName: '1185',
  longName: _longName,
  agencyName: 'E.T. Urbanos Los Chinos (ETUCHISA)',
  directionId: 0,
);

Future<void> _pump(
  WidgetTester tester, {
  required bool isLive,
  TransportRoute route = _route,
  double width = 400,
}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: TransportListLocalizations.localizationsDelegates,
      supportedLocales: TransportListLocalizations.supportedLocales,
      locale: const Locale('es'),
      home: Scaffold(
        body: TransportTile(
          route: route,
          onTap: () {},
          directionLabel: _direction,
          isLive: isLive,
        ),
      ),
    ),
  );
}

void main() {
  group('TransportTile live badge', () {
    testWidgets('isLive shows the badge next to the subtitle', (tester) async {
      await _pump(tester, isLive: true);

      expect(find.text('en vivo'), findsOneWidget);
      expect(find.text(_direction), findsOneWidget);
    });

    testWidgets('not live shows no badge', (tester) async {
      await _pump(tester, isLive: false);

      expect(find.text('en vivo'), findsNothing);
      expect(find.text(_direction), findsOneWidget);
    });

    testWidgets('a card without subtitle still shows the badge', (
      tester,
    ) async {
      await _pump(
        tester,
        isLive: true,
        route: const TransportRoute(
          id: '1',
          code: '1:1:0:01',
          name: '1',
          shortName: '1',
          headsign: 'Centro',
        ),
      );

      expect(find.text('en vivo'), findsOneWidget);
    });

    testWidgets(
      'at 320 px the badge keeps the subtitle and does not overflow',
      (tester) async {
        await _pump(tester, isLive: true, width: 320);

        expect(tester.takeException(), isNull);
        expect(find.text(_direction), findsOneWidget);
        expect(find.text('en vivo'), findsOneWidget);
      },
    );
  });
}
