import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_transport_list/trufi_core_transport_list.dart';

const _longName = 'Ensenada (Puente Piedra) – Villa El Salvador';

TransportRoute _route({String? longName = _longName, String? headsign}) =>
    TransportRoute(
      id: '1185:0',
      code: '1185:0',
      name: '1185',
      shortName: '1185',
      longName: longName,
      agencyName: 'E.T. Urbanos Los Chinos (ETUCHISA)',
      headsign: headsign,
      directionId: 0,
    );

Future<void> _pump(
  WidgetTester tester,
  TransportRoute route, {
  String? directionLabel,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TransportTile(
          route: route,
          onTap: () {},
          directionLabel: directionLabel,
        ),
      ),
    ),
  );
}

void main() {
  group('TransportTile direction label', () {
    testWidgets('AC1: the label is the subtitle, exact text, in place of the '
        'headsign', (tester) async {
      await _pump(
        tester,
        _route(headsign: 'Villa El Salvador'),
        directionLabel: 'Ensenada → Villa El Salvador',
      );

      expect(find.text(_longName), findsOneWidget);
      expect(find.text('Ensenada → Villa El Salvador'), findsOneWidget);
      expect(find.text('Villa El Salvador'), findsNothing);
    });

    testWidgets('AC2: no label -> the subtitle is the raw headsign '
        '(as today)', (tester) async {
      await _pump(tester, _route(headsign: 'Villa El Salvador'));

      expect(find.text(_longName), findsOneWidget);
      expect(find.text('Villa El Salvador'), findsOneWidget);
      expect(find.byIcon(Icons.route_rounded), findsOneWidget);
    });

    testWidgets('AC6: no longName -> the headsign is the title and there is '
        'no subtitle', (tester) async {
      await _pump(
        tester,
        _route(longName: null, headsign: 'Villa El Salvador'),
        directionLabel: 'Ensenada → Villa El Salvador',
      );

      expect(find.text('Villa El Salvador'), findsOneWidget);
      expect(find.text('Ensenada → Villa El Salvador'), findsNothing);
      expect(find.byIcon(Icons.route_rounded), findsNothing);
    });

    testWidgets('AC6: empty longName -> still no subtitle', (tester) async {
      await _pump(
        tester,
        _route(longName: '', headsign: 'Ensenada'),
        directionLabel: 'Ensenada → Villa El Salvador',
      );

      expect(find.text('Ensenada'), findsOneWidget);
      expect(find.text('Ensenada → Villa El Salvador'), findsNothing);
      expect(find.byIcon(Icons.route_rounded), findsNothing);
    });
  });
}
