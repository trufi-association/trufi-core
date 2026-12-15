import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_poi_layers/trufi_core_poi_layers.dart';

/// trufi-lima#27 in the list of overlapping POIs: a stop's long name replaces
/// the category label under its name; any other POI looks as before.
const category = POICategoryConfig(
  name: 'transport',
  displayName: 'Paraderos',
  count: 1,
  color: Colors.teal,
  weight: 0,
);

const longName = 'AV. O. BENAVIDES - AV. UNIVERSITARIA';

POI poi({
  String id = 'node/1',
  String name = 'OBE_UNI',
  Map<String, dynamic> properties = const {},
}) => POI(
  id: id,
  position: const LatLng(-12.05, -77.04),
  name: name,
  category: category,
  subcategory: 'bus_stop',
  properties: properties,
);

Widget host(List<POI> pois) => MaterialApp(
  localizationsDelegates: POILayersLocalizations.localizationsDelegates,
  supportedLocales: POILayersLocalizations.supportedLocales,
  home: Scaffold(
    body: POISelectionSheet(pois: pois, onPOISelected: (_) {}),
  ),
);

List<String> texts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
    .toList();

void main() {
  testWidgets('the long name sits under the name and replaces the category '
      'label', (tester) async {
    await tester.pumpWidget(
      host([
        poi(properties: {'longName': longName}),
      ]),
    );

    expect(find.text('OBE_UNI'), findsOneWidget);
    expect(find.text(longName), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(longName)).dy,
      greaterThan(tester.getBottomLeft(find.text('OBE_UNI')).dy - 0.5),
    );
    expect(find.text('Paraderos'), findsNothing);
  });

  testWidgets('without a long name the tile is as before, category label '
      'included', (tester) async {
    await tester.pumpWidget(host([poi()]));
    final before = texts(tester);

    expect(find.text('Paraderos'), findsOneWidget);

    await tester.pumpWidget(
      host([
        poi(properties: {'longName': longName}),
      ]),
    );
    final withLongName = texts(tester);
    expect(before.where((t) => !withLongName.contains(t)).toList(), [
      'Paraderos',
    ]);
    expect(withLongName.where((t) => !before.contains(t)).toList(), [longName]);
  });

  for (final unusable in <Object>['obe_ UNI', '', '  ', 5]) {
    testWidgets('an unusable long name ($unusable) keeps the category label', (
      tester,
    ) async {
      await tester.pumpWidget(host([poi()]));
      final without = texts(tester);

      await tester.pumpWidget(
        host([
          poi(properties: {'longName': unusable}),
        ]),
      );

      expect(texts(tester), without);
    });
  }

  testWidgets('only the stop with a long name changes in a mixed list', (
    tester,
  ) async {
    await tester.pumpWidget(
      host([
        poi(properties: {'longName': longName}),
        poi(id: 'node/2', name: 'Other stop'),
      ]),
    );

    expect(find.text(longName), findsOneWidget);
    expect(find.text('Paraderos'), findsOneWidget);
  });

  testWidgets('a 39+ character long name at text scale 1.3 on 360 dp does not '
      'overflow more than the sheet already does and takes at most 2 lines', (
    tester,
  ) async {
    const veryLong = 'AV. O. BENAVIDES - AV. UNIVERSITARIA CRUCE PRINCIPAL';
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Widget scaled(String long) => MediaQuery(
      data: const MediaQueryData(
        size: Size(360, 800),
        textScaler: TextScaler.linear(1.3),
      ),
      child: host([
        poi(properties: {'longName': long}),
      ]),
    );

    await tester.pumpWidget(scaled('SHORT NAME'));
    tester.takeException();
    final oneLine = tester.getSize(find.text('SHORT NAME')).height;
    // Only with the test font (every glyph a full square) the sheet's own
    // header overflows at 1.3x on 360 dp, also without a long name; it is not
    // shown on a device. The long name must not add to it.
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 800),
          textScaler: TextScaler.linear(1.3),
        ),
        child: host([poi()]),
      ),
    );
    final baseline = tester.takeException().toString();

    await tester.pumpWidget(scaled(veryLong));

    expect(tester.takeException().toString(), baseline);
    expect(tester.widget<Text>(find.text(veryLong)).maxLines, 2);
    expect(
      tester.getSize(find.text(veryLong)).height,
      lessThanOrEqualTo(oneLine * 2 + 0.5),
    );
  });
}
