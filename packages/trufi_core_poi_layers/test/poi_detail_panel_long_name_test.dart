import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_poi_layers/trufi_core_poi_layers.dart';

/// trufi-lima#27: a stop named by a short code (`OBE_UNI`) shows its long name
/// where the sheet showed the category label ("Paraderos"). A POI without a
/// usable `longName` looks as before.
const stopType = POISubcategoryConfig(
  name: 'bus_stop',
  displayName: 'Paraderos',
  count: 1,
  color: Colors.teal,
);

const category = POICategoryConfig(
  name: 'transport',
  displayName: 'Paraderos',
  count: 1,
  color: Colors.teal,
  weight: 0,
  subcategories: [stopType],
);

const longName = 'AV. O. BENAVIDES - AV. UNIVERSITARIA';

POI poi({
  String name = 'OBE_UNI',
  Map<String, dynamic> properties = const {},
}) => POI(
  id: 'node/1',
  position: const LatLng(-12.05, -77.04),
  name: name,
  category: category,
  subcategory: 'bus_stop',
  properties: properties,
);

Widget host(POI poi) => MaterialApp(
  localizationsDelegates: POILayersLocalizations.localizationsDelegates,
  supportedLocales: POILayersLocalizations.supportedLocales,
  home: Scaffold(
    body: POIDetailPanel(
      poi: poi,
      onClose: () {},
      onSetAsOrigin: () {},
      onSetAsDestination: () {},
    ),
  ),
);

Set<String> texts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
    .toSet();

void main() {
  group('POI.longName', () {
    test('returns the trimmed string', () {
      expect(poi(properties: {'longName': '  $longName '}).longName, longName);
    });

    test('is null when absent', () {
      expect(poi().longName, isNull);
    });

    test('is null when empty or whitespace only', () {
      expect(poi(properties: {'longName': ''}).longName, isNull);
      expect(poi(properties: {'longName': ' \t\n '}).longName, isNull);
    });

    test('is null when not a string', () {
      expect(poi(properties: {'longName': 5}).longName, isNull);
      expect(poi(properties: {'longName': true}).longName, isNull);
    });

    test('is null when equal to the name ignoring case and whitespace', () {
      expect(
        poi(
          name: 'Av. Brasil',
          properties: {'longName': 'AV.  brasil '},
        ).longName,
        isNull,
      );
      expect(
        poi(name: 'AV BRASIL', properties: {'longName': 'avbrasil'}).longName,
        isNull,
      );
    });

    test('ignores the description property', () {
      expect(poi(properties: {'description': longName}).longName, isNull);
    });
  });

  testWidgets('the long name sits under the bold name and replaces the '
      'category label', (tester) async {
    await tester.pumpWidget(host(poi(properties: {'longName': longName})));

    final name = tester.widget<Text>(find.text('OBE_UNI'));
    expect(name.style?.fontWeight, FontWeight.w600);
    expect(find.text(longName), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(longName)).dy,
      greaterThan(tester.getBottomLeft(find.text('OBE_UNI')).dy - 0.5),
    );
    expect(
      tester.getTopLeft(find.text(longName)).dx,
      tester.getTopLeft(find.text('OBE_UNI')).dx,
    );
    expect(find.text('Paraderos'), findsNothing);
  });

  testWidgets('without a long name the sheet is as before, category label '
      'included', (tester) async {
    await tester.pumpWidget(host(poi()));

    expect(find.text('Paraderos'), findsOneWidget);
    expect(texts(tester).contains(longName), isFalse);
    final withEmpty = texts(tester);

    await tester.pumpWidget(host(poi(properties: {'longName': longName})));
    expect(texts(tester).difference(withEmpty), {longName});
    expect(withEmpty.difference(texts(tester)), {'Paraderos'});
  });

  for (final unusable in <Object>['obe_ UNI', '', '  ', 5]) {
    testWidgets('an unusable long name ($unusable) keeps the category label', (
      tester,
    ) async {
      await tester.pumpWidget(host(poi()));
      final without = texts(tester);

      await tester.pumpWidget(host(poi(properties: {'longName': unusable})));

      expect(texts(tester), without);
      expect(find.text('Paraderos'), findsOneWidget);
    });
  }

  testWidgets('copying still copies the name, not the long name', (
    tester,
  ) async {
    final copied = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(host(poi(properties: {'longName': longName})));

    await tester.tap(find.byIcon(Icons.copy_rounded));
    await tester.pump();

    expect(copied, ['OBE_UNI']);
  });

  testWidgets('a 39+ character long name at text scale 1.3 on 360 dp does not '
      'overflow and takes at most 2 lines', (tester) async {
    const veryLong = 'AV. O. BENAVIDES - AV. UNIVERSITARIA CRUCE PRINCIPAL';
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Widget scaled(String long) => MediaQuery(
      data: const MediaQueryData(
        size: Size(360, 800),
        textScaler: TextScaler.linear(1.3),
      ),
      child: host(poi(properties: {'longName': long})),
    );

    await tester.pumpWidget(scaled('SHORT NAME'));
    final oneLine = tester.getSize(find.text('SHORT NAME')).height;

    await tester.pumpWidget(scaled(veryLong));

    expect(tester.takeException(), isNull);
    final text = tester.widget<Text>(find.text(veryLong));
    expect(text.maxLines, 2);
    expect(
      tester.getSize(find.text(veryLong)).height,
      lessThanOrEqualTo(oneLine * 2 + 0.5),
    );
  });
}
