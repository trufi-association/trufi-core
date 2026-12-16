import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;

/// trufi-lima#27: boarding, alighting and transfer stops of the itinerary
/// timeline show the long stop name under the code; intermediate stops,
/// traveller places and stops without a long name stay as they were.
/// Stop values come from the Lima feed of 2026-12-14 (route 1132) and from
/// the production plan Callao -> La Victoria (ATU stops).
void main() {
  final day = DateTime(2026, 12, 14, 8);

  routing.Place traveller(String name) =>
      routing.Place(name: name, lat: -12.05, lon: -77.10);

  routing.Place stop(
    String name, {
    String? code,
    String? desc,
    DateTime? arrival,
  }) => routing.Place(
    name: name,
    lat: -12.05,
    lon: -77.10,
    stopId: '1:$name',
    stopCode: code,
    stopDesc: desc,
    arrivalTime: arrival,
  );

  routing.Leg leg({
    required String mode,
    required int startMinute,
    required int minutes,
    required routing.Place from,
    required routing.Place to,
    List<routing.Place>? intermediates,
  }) => routing.Leg(
    mode: mode,
    startTime: day.add(Duration(minutes: startMinute)),
    endTime: day.add(Duration(minutes: startMinute + minutes)),
    duration: Duration(minutes: minutes),
    distance: minutes * 150.0,
    transitLeg: mode != 'WALK',
    route: mode == 'WALK'
        ? null
        : routing.Route(gtfsId: '1:1132', shortName: '1132'),
    shortName: mode == 'WALK' ? null : '1132',
    fromPlace: from,
    toPlace: to,
    intermediatePlaces: intermediates,
  );

  routing.Itinerary walkBusWalkBusWalk({
    required routing.Place boardingA,
    required routing.Place alightingA,
    required routing.Place boardingB,
    required routing.Place alightingB,
    List<routing.Place>? intermediatesA,
  }) {
    final legs = [
      leg(
        mode: 'WALK',
        startMinute: 0,
        minutes: 4,
        from: traveller('Origin'),
        to: boardingA,
      ),
      leg(
        mode: 'BUS',
        startMinute: 4,
        minutes: 20,
        from: boardingA,
        to: alightingA,
        intermediates: intermediatesA,
      ),
      leg(
        mode: 'WALK',
        startMinute: 24,
        minutes: 3,
        from: alightingA,
        to: boardingB,
      ),
      leg(
        mode: 'BUS',
        startMinute: 27,
        minutes: 20,
        from: boardingB,
        to: alightingB,
      ),
      leg(
        mode: 'WALK',
        startMinute: 47,
        minutes: 5,
        from: alightingB,
        to: traveller('Destination'),
      ),
    ];
    return routing.Itinerary(
      legs: legs,
      startTime: day,
      endTime: day.add(const Duration(minutes: 52)),
      walkTime: const Duration(minutes: 12),
      duration: const Duration(minutes: 52),
      walkDistance: 1800,
    );
  }

  Widget host(routing.Itinerary itinerary, {double textScale = 1}) =>
      Provider<AppConfiguration?>.value(
        value: AppConfiguration(appName: 'Test', screens: const []),
        child: MaterialApp(
          localizationsDelegates:
              HomeScreenLocalizations.localizationsDelegates,
          supportedLocales: HomeScreenLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(body: ItineraryDetailContent(itinerary: itinerary)),
        ),
      );

  List<String?> texts(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((text) => text.data)
      .toList();

  void expectStacked(WidgetTester tester, String upper, String lower) {
    expect(
      tester.getBottomLeft(find.text(upper)).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text(lower)).dy),
      reason: '"$upper" should sit above "$lower"',
    );
  }

  final lamOmi = stop(
    'LAM_OMI',
    code: '1.LAM_OMI',
    desc: 'CALLE LAMBDA - CALLE OMICRON',
  );
  final obeUni = stop(
    'OBE_UNI',
    code: '1.OBE_UNI',
    desc: 'AV. O. BENAVIDES - AV. UNIVERSITARIA',
    arrival: DateTime(2026, 12, 14, 8, 17),
  );
  final graPar = stop(
    'GRA_PAR',
    code: '2.GRA_PAR',
    desc: 'AV. GRAU - AV. PARINACOCHAS',
  );
  final phuBau = stop(
    'PHU_BAU',
    code: '1.PHU_BAU',
    desc: 'PROLONGACION HUANUCO-AV. BAUZA',
  );
  final pilotIntermediates = [
    stop(
      'MEI_OBE',
      code: '1.MEI_OBE',
      desc: 'AV. E. MEIGGS - AV. O. BENAVIDES',
    ),
    stop(
      'OBE_SMA',
      code: '1.OBE_SMA',
      desc: 'AV. O. BENAVIDES - PDRO. SAN MARCOS',
    ),
  ];
  final pilotItinerary = walkBusWalkBusWalk(
    boardingA: lamOmi,
    alightingA: obeUni,
    boardingB: graPar,
    alightingB: phuBau,
    intermediatesA: pilotIntermediates,
  );

  testWidgets('boarding, alighting and transfer stops show the long name '
      'right under the code', (tester) async {
    await tester.pumpWidget(host(pilotItinerary));
    await tester.pumpAndSettle();

    const rows = [
      ('LAM_OMI', 'CALLE LAMBDA - CALLE OMICRON', 'OBE_UNI'),
      ('OBE_UNI', 'AV. O. BENAVIDES - AV. UNIVERSITARIA', 'GRA_PAR'),
      ('GRA_PAR', 'AV. GRAU - AV. PARINACOCHAS', 'PHU_BAU'),
      ('PHU_BAU', 'PROLONGACION HUANUCO-AV. BAUZA', 'Destination'),
    ];
    for (final (code, longName, nextRow) in rows) {
      expect(find.text(code), findsOneWidget);
      expect(find.text(longName), findsOneWidget);
      expectStacked(tester, code, longName);
      expectStacked(tester, longName, nextRow);
      expect(
        tester.getTopLeft(find.text(longName)).dx,
        tester.getTopLeft(find.text(code)).dx,
        reason: 'the long name is left-aligned with the code',
      );
    }
  });

  testWidgets('the time stays aligned with the code line, not the cell', (
    tester,
  ) async {
    await tester.pumpWidget(host(pilotItinerary));
    await tester.pumpAndSettle();

    final time = find.text('8:17 AM');
    expect(time, findsOneWidget);
    expect(
      tester.getCenter(time).dy,
      moreOrLessEquals(tester.getCenter(find.text('OBE_UNI')).dy, epsilon: 1),
    );
  });

  testWidgets('expanded intermediate stops show the code only', (tester) async {
    await tester.pumpWidget(host(pilotItinerary));
    await tester.pumpAndSettle();

    await tester.tap(find.text('2 stops'));
    await tester.pumpAndSettle();

    expect(find.text('MEI_OBE'), findsOneWidget);
    expect(find.text('OBE_SMA'), findsOneWidget);
    expect(find.text('AV. E. MEIGGS - AV. O. BENAVIDES'), findsNothing);
    expect(find.text('AV. O. BENAVIDES - PDRO. SAN MARCOS'), findsNothing);
  });

  testWidgets('traveller origin and destination look as before', (
    tester,
  ) async {
    await tester.pumpWidget(host(pilotItinerary));
    await tester.pumpAndSettle();

    for (final name in ['Origin', 'Destination']) {
      expect(find.text(name), findsOneWidget);
      final row = find
          .ancestor(of: find.text(name), matching: find.byType(Row))
          .first;
      expect(tester.getSize(row).height, 32, reason: '"$name" row height');
    }
  });

  testWidgets('ATU stops (district as desc, no code) show only the name', (
    tester,
  ) async {
    // Itinerary 1 of refs/prod-plan-callao-lavictoria.json.
    final withDistrict = walkBusWalkBusWalk(
      boardingA: stop(
        'AV. OSCAR R. BENAVIDES / AV. ALEJANDRO GRANDA',
        desc: 'BELLAVISTA',
      ),
      alightingA: stop(
        'AV. OSCAR R. BENAVIDES / AV. UNIVERSITARIA',
        desc: 'LIMA',
      ),
      boardingB: stop(
        'AV. OSCAR R. BENAVIDES / AV. AURELIO GARCÍA Y GARCÍA',
        desc: 'LIMA',
      ),
      alightingB: stop(
        'AV. PARINACOCHAS / JR. HIPOLITO UNANUE',
        desc: 'LA VICTORIA',
      ),
    );
    final withoutDesc = walkBusWalkBusWalk(
      boardingA: stop('AV. OSCAR R. BENAVIDES / AV. ALEJANDRO GRANDA'),
      alightingA: stop('AV. OSCAR R. BENAVIDES / AV. UNIVERSITARIA'),
      boardingB: stop('AV. OSCAR R. BENAVIDES / AV. AURELIO GARCÍA Y GARCÍA'),
      alightingB: stop('AV. PARINACOCHAS / JR. HIPOLITO UNANUE'),
    );

    await tester.pumpWidget(host(withoutDesc));
    await tester.pumpAndSettle();
    final baseline = texts(tester);

    await tester.pumpWidget(host(withDistrict));
    await tester.pumpAndSettle();

    for (final district in ['BELLAVISTA', 'LIMA', 'LA VICTORIA']) {
      expect(find.text(district), findsNothing);
    }
    expect(texts(tester), baseline);
  });

  testWidgets('a desc equal to the name, or blank, adds no second line', (
    tester,
  ) async {
    final echoes = walkBusWalkBusWalk(
      boardingA: stop('LAM_OMI', code: '1.LAM_OMI', desc: 'lam_omi'),
      alightingA: stop('OBE_UNI', code: '1.OBE_UNI', desc: ' Obe_Uni '),
      boardingB: stop(
        'PLAZA SAN MARTIN',
        code: '1.PSM',
        desc: 'plaza  san martin',
      ),
      alightingB: stop('PHU_BAU', code: '1.PHU_BAU', desc: '   '),
    );
    final plain = walkBusWalkBusWalk(
      boardingA: stop('LAM_OMI', code: '1.LAM_OMI'),
      alightingA: stop('OBE_UNI', code: '1.OBE_UNI'),
      boardingB: stop('PLAZA SAN MARTIN', code: '1.PSM'),
      alightingB: stop('PHU_BAU', code: '1.PHU_BAU'),
    );

    await tester.pumpWidget(host(plain));
    await tester.pumpAndSettle();
    final baseline = texts(tester);

    await tester.pumpWidget(host(echoes));
    await tester.pumpAndSettle();

    expect(texts(tester), baseline);
  });

  testWidgets('a 39-character long name at text scale 1.3 on a 360 dp '
      'screen wraps to at most two lines without overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const longName = 'PROLONGACION HUANUCO-AV. GARCIA NARANJO';
    final itinerary = walkBusWalkBusWalk(
      boardingA: stop('PHU_GAN', code: '2.PHU_GAN', desc: longName),
      alightingA: obeUni,
      boardingB: graPar,
      alightingB: phuBau,
    );

    await tester.pumpWidget(host(itinerary, textScale: 1.3));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final finder = find.text(longName);
    expect(finder, findsOneWidget);
    expectStacked(tester, 'PHU_GAN', longName);

    final paragraph = tester.renderObject<RenderParagraph>(finder);
    final oneLine = TextPainter(
      text: paragraph.text,
      textDirection: TextDirection.ltr,
      textScaler: paragraph.textScaler,
    )..layout();
    addTearDown(oneLine.dispose);
    expect(paragraph.size.height, greaterThan(oneLine.height + 0.5));
    expect(paragraph.size.height, lessThanOrEqualTo(oneLine.height * 2 + 0.5));
  });
}
