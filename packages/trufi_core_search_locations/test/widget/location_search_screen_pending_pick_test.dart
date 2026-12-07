import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_search_locations/trufi_core_search_locations.dart';

/// trufi-app#88 — "Your Location" and "Choose on Map" await a pick that can
/// take a long time (a GPS fix, the map picker). While it is pending the row
/// must show it and ignore a second tap, and a result that arrives when the
/// search screen is no longer the current route must not pop whatever page
/// is on top.
class _Service implements SearchLocationService {
  @override
  Future<List<SearchLocation>> search(String query) async => const [];

  @override
  Future<SearchLocation?> reverse(double latitude, double longitude) async =>
      null;

  @override
  void dispose() {}
}

const _plaza = SearchLocation(
  id: 'pick:plaza',
  displayName: 'Plaza Colón',
  address: 'Cochabamba',
  latitude: -17.3882,
  longitude: -66.1557,
);

void main() {
  SearchLocation? picked;
  var pushedPopped = false;

  Future<void> pumpScreen(
    WidgetTester tester, {
    Future<SearchLocation?> Function()? onYourLocation,
    Future<SearchLocation?> Function()? onChooseOnMap,
  }) async {
    picked = null;
    pushedPopped = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates:
            SearchLocationsLocalizations.localizationsDelegates,
        supportedLocales: SearchLocationsLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await Navigator.push<SearchLocation>(
                context,
                MaterialPageRoute(
                  builder: (_) => LocationSearchScreen(
                    isOrigin: true,
                    searchService: _Service(),
                    onYourLocation: onYourLocation ?? () async => null,
                    onChooseOnMap: onChooseOnMap ?? () async => null,
                  ),
                ),
              );
              pushedPopped = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  const chooseOnMapText = 'Choose on Map';
  const yourLocationText = 'Your Location';

  /// The spinner inside the row titled [title] (the row is the InkWell that
  /// holds the title).
  Finder spinnerIn(String title) => find.descendant(
    of: find
        .ancestor(of: find.text(title), matching: find.byType(InkWell))
        .first,
    matching: find.byType(CircularProgressIndicator),
  );

  Future<void> tapRow(WidgetTester tester, String title) async {
    await tester.tap(find.text(title));
    await tester.pump();
  }

  for (final row in [
    (name: 'Choose on Map', title: chooseOnMapText, isMap: true),
    (name: 'Your Location', title: yourLocationText, isMap: false),
  ]) {
    Future<void> pumpWith(
      WidgetTester tester,
      Future<SearchLocation?> Function() callback,
    ) => pumpScreen(
      tester,
      onChooseOnMap: row.isMap ? callback : null,
      onYourLocation: row.isMap ? null : callback,
    );

    testWidgets('AC1 ${row.name}: while the pick is pending the row shows a '
        'spinner and a second tap does not call again', (tester) async {
      final gate = Completer<SearchLocation?>();
      var calls = 0;
      await pumpWith(tester, () {
        calls++;
        return gate.future;
      });
      expect(spinnerIn(row.title), findsNothing);

      await tapRow(tester, row.title);

      expect(calls, 1);
      expect(spinnerIn(row.title), findsOneWidget);

      await tapRow(tester, row.title);

      expect(calls, 1);
    });

    testWidgets('AC1 ${row.name}: a pick that ends with no location frees the '
        'row and the screen stays', (tester) async {
      final gates = <Completer<SearchLocation?>>[];
      await pumpWith(tester, () {
        final gate = Completer<SearchLocation?>();
        gates.add(gate);
        return gate.future;
      });

      await tapRow(tester, row.title);
      expect(spinnerIn(row.title), findsOneWidget);

      gates.single.complete(null);
      await tester.pump();
      await tester.pump();

      expect(spinnerIn(row.title), findsNothing);
      expect(find.byType(LocationSearchScreen), findsOneWidget);
      expect(pushedPopped, isFalse);

      await tapRow(tester, row.title);

      expect(gates, hasLength(2));
      expect(find.byType(LocationSearchScreen), findsOneWidget);
    });

    testWidgets('AC2 ${row.name}: a location that arrives while another '
        'page is on top does not pop that page', (tester) async {
      final gate = Completer<SearchLocation?>();
      await pumpWith(tester, () {
        final searchContext = tester.element(find.byType(LocationSearchScreen));
        unawaited(
          Navigator.push<int>(
            searchContext,
            MaterialPageRoute<int>(
              builder: (_) => const Scaffold(body: Text('on top')),
            ),
          ),
        );
        return gate.future;
      });

      await tester.tap(find.text(row.title));
      await tester.pumpAndSettle();
      expect(find.text('on top'), findsOneWidget);

      gate.complete(_plaza);
      await tester.pumpAndSettle();

      expect(find.text('on top'), findsOneWidget);
      expect(picked, isNull);
      expect(pushedPopped, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AC3 ${row.name}: a location that arrives while the search '
        'screen is on top pops it and is returned as is', (tester) async {
      final gate = Completer<SearchLocation?>();
      await pumpWith(tester, () => gate.future);

      await tapRow(tester, row.title);
      gate.complete(_plaza);
      await tester.pumpAndSettle();

      expect(find.byType(LocationSearchScreen), findsNothing);
      expect(pushedPopped, isTrue);
      expect(picked, isNotNull);
      expect(picked!.id, 'pick:plaza');
    });
  }

  // One pick at a time: the rider's last choice must not be replaced by
  // whichever pick happens to finish first.
  for (final pair in [
    (
      pending: 'Choose on Map',
      pendingTitle: chooseOnMapText,
      other: 'Your Location',
      otherTitle: yourLocationText,
      pendingIsMap: true,
    ),
    (
      pending: 'Your Location',
      pendingTitle: yourLocationText,
      other: 'Choose on Map',
      otherTitle: chooseOnMapText,
      pendingIsMap: false,
    ),
  ]) {
    testWidgets('AC1 while ${pair.pending} is pending, ${pair.other} does not '
        'start', (tester) async {
      final gate = Completer<SearchLocation?>();
      var pendingCalls = 0;
      var otherCalls = 0;
      Future<SearchLocation?> pendingCb() {
        pendingCalls++;
        return gate.future;
      }

      Future<SearchLocation?> otherCb() async {
        otherCalls++;
        return null;
      }

      await pumpScreen(
        tester,
        onChooseOnMap: pair.pendingIsMap ? pendingCb : otherCb,
        onYourLocation: pair.pendingIsMap ? otherCb : pendingCb,
      );

      await tapRow(tester, pair.pendingTitle);
      expect(pendingCalls, 1);
      expect(spinnerIn(pair.pendingTitle), findsOneWidget);

      await tapRow(tester, pair.otherTitle);

      expect(otherCalls, 0);
      expect(pendingCalls, 1);
      expect(spinnerIn(pair.pendingTitle), findsOneWidget);
      expect(spinnerIn(pair.otherTitle), findsNothing);
      expect(
        tester
            .widget<InkWell>(
              find
                  .ancestor(
                    of: find.text(pair.otherTitle),
                    matching: find.byType(InkWell),
                  )
                  .first,
            )
            .onTap,
        isNull,
      );
    });
  }

  testWidgets('AC2 back pressed while a pick is pending: the late result '
      'pops nothing', (tester) async {
    final gate = Completer<SearchLocation?>();
    await pumpScreen(tester, onChooseOnMap: () => gate.future);

    await tapRow(tester, chooseOnMapText);
    final searchContext = tester.element(find.byType(LocationSearchScreen));
    Navigator.pop(searchContext);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(LocationSearchScreen), findsOneWidget);

    gate.complete(_plaza);
    await tester.pumpAndSettle();

    expect(find.text('open'), findsOneWidget);
    expect(find.byType(LocationSearchScreen), findsNothing);
    expect(picked, isNull);
    expect(tester.takeException(), isNull);
  });
}
