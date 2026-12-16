import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_poi_layers/trufi_core_poi_layers.dart';

/// trufi-lima#27 on the wide layout: a stop's long name replaces the category
/// label under its name in the compact card; any other POI looks as before.
const stopType = POISubcategoryConfig(
  name: 'bus_stop',
  displayName: 'Paraderos',
  count: 1,
  color: Colors.teal,
);

const category = POICategoryConfig(
  name: 'transport',
  displayName: 'Transport',
  count: 1,
  color: Colors.teal,
  weight: 0,
  subcategories: [stopType],
);

const longName = 'AV. O. BENAVIDES - AV. UNIVERSITARIA';

POI poi([Map<String, dynamic> properties = const {}]) => POI(
  id: 'node/1',
  position: const LatLng(-12.05, -77.04),
  name: 'OBE_UNI',
  category: category,
  subcategory: 'bus_stop',
  properties: properties,
);

Widget host(POI poi, {double textScale = 1.0}) => MaterialApp(
  localizationsDelegates: HomeScreenLocalizations.localizationsDelegates,
  supportedLocales: HomeScreenLocalizations.supportedLocales,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: Scaffold(
    body: Align(
      alignment: AlignmentDirectional.bottomStart,
      child: SizedBox(
        width: 340,
        child: POICompactCard(
          poi: poi,
          onClose: () {},
          onSetAsOrigin: () {},
          onSetAsDestination: () {},
        ),
      ),
    ),
  ),
);

Set<String> texts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
    .toSet();

Future<void> pumpWide(WidgetTester tester, Widget widget) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(widget);
}

void main() {
  testWidgets('the long name sits under the bold name and replaces the '
      'category label', (tester) async {
    await pumpWide(tester, host(poi({'longName': longName})));

    expect(
      tester.widget<Text>(find.text('OBE_UNI')).style?.fontWeight,
      FontWeight.w600,
    );
    expect(find.text(longName), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(longName)).dy,
      greaterThan(tester.getBottomLeft(find.text('OBE_UNI')).dy - 0.5),
    );
    expect(find.text('Paraderos'), findsNothing);
  });

  testWidgets('without a long name the card is as before, category label '
      'included', (tester) async {
    await pumpWide(tester, host(poi()));
    final without = texts(tester);
    expect(find.text('Paraderos'), findsOneWidget);

    await pumpWide(tester, host(poi({'longName': longName})));
    expect(texts(tester).difference(without), {longName});
    expect(without.difference(texts(tester)), {'Paraderos'});
  });

  for (final unusable in <Object>['obe_ UNI', '', '  ', 5]) {
    testWidgets('an unusable long name ($unusable) keeps the category label', (
      tester,
    ) async {
      await pumpWide(tester, host(poi()));
      final without = texts(tester);

      await pumpWide(tester, host(poi({'longName': unusable})));

      expect(texts(tester), without);
    });
  }

  testWidgets('a 39+ character long name at text scale 1.3 does not overflow '
      'and takes at most 2 lines', (tester) async {
    const veryLong = 'AV. O. BENAVIDES - AV. UNIVERSITARIA CRUCE PRINCIPAL';
    await pumpWide(
      tester,
      host(poi({'longName': 'SHORT NAME'}), textScale: 1.3),
    );
    final oneLine = tester.getSize(find.text('SHORT NAME')).height;

    await pumpWide(tester, host(poi({'longName': veryLong}), textScale: 1.3));

    expect(tester.takeException(), isNull);
    expect(tester.widget<Text>(find.text(veryLong)).maxLines, 2);
    expect(
      tester.getSize(find.text(veryLong)).height,
      lessThanOrEqualTo(oneLine * 2 + 0.5),
    );
  });
}
