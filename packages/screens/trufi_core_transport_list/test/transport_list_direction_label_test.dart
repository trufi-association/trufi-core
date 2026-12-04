import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_transport_list/trufi_core_transport_list.dart';

/// In-memory provider: `routes` is the whole feed, `filteredRoutes` what the
/// list shows (the base class `filter` narrows it, as in production).
class _FakeProvider extends TransportListDataProvider {
  _FakeProvider(List<TransportRoute> routes) {
    state = TransportListState(
      routes: routes,
      filteredRoutes: routes,
      isLoading: false,
    );
  }

  @override
  Future<void> load() async {}

  @override
  Future<void> refresh() async {}

  @override
  Future<TransportRouteDetails?> getRouteDetails(String code) async => null;
}

/// A feed with its own match policy (the base class allows overriding
/// `filter`): the query is matched against the headsign only, so one pattern
/// of a two-way route can stay visible while its sibling is filtered out.
class _HeadsignFilterProvider extends _FakeProvider {
  _HeadsignFilterProvider(super.routes);

  @override
  void filter(String query) {
    final q = query.toLowerCase();
    state = state.copyWith(
      filteredRoutes: state.routes
          .where((r) => (r.headsign ?? '').toLowerCase().contains(q))
          .toList(),
    );
    notifySafe();
  }
}

/// A feed whose `filter` returns NEW TransportRoute objects (same ids and
/// fields as `state.routes`), as a provider that rebuilds its models would.
class _CopyingFilterProvider extends _FakeProvider {
  _CopyingFilterProvider(super.routes);

  @override
  void filter(String query) {
    final q = query.toLowerCase();
    state = state.copyWith(
      filteredRoutes: state.routes
          .where((r) => (r.longName ?? '').toLowerCase().contains(q))
          .map(
            (r) => TransportRoute(
              id: r.id,
              code: r.code,
              name: r.name,
              shortName: r.shortName,
              longName: r.longName,
              agencyName: r.agencyName,
              headsign: r.headsign,
              directionId: r.directionId,
            ),
          )
          .toList(),
    );
    notifySafe();
  }
}

const _agency = 'E.T. Urbanos Los Chinos (ETUCHISA)';

TransportRoute _pattern({
  required String id,
  required String shortName,
  required String longName,
  required int directionId,
  required String headsign,
}) => TransportRoute(
  id: id,
  code: id,
  name: shortName,
  shortName: shortName,
  longName: longName,
  agencyName: _agency,
  headsign: headsign,
  directionId: directionId,
);

TransportRoute _villa() => _pattern(
  id: '1185:0',
  shortName: '1185',
  longName: 'Ensenada (Puente Piedra) – Villa El Salvador',
  directionId: 0,
  headsign: 'Villa El Salvador',
);

TransportRoute _ensenada() => _pattern(
  id: '1185:1',
  shortName: '1185',
  longName: 'Ensenada (Puente Piedra) – Villa El Salvador',
  directionId: 1,
  headsign: 'Ensenada',
);

TransportRoute _minka() => _pattern(
  id: '1481:0',
  shortName: '1481',
  longName: 'Jicamarca (S.J.L.) – Minka (Callao)',
  directionId: 0,
  headsign: 'Minka',
);

TransportRoute _jicamarca() => _pattern(
  id: '1481:1',
  shortName: '1481',
  longName: 'Jicamarca (S.J.L.) – Minka (Callao)',
  directionId: 1,
  headsign: 'Jicamarca',
);

Future<void> _pump(WidgetTester tester, _FakeProvider provider) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: TransportListLocalizations.localizationsDelegates,
      supportedLocales: TransportListLocalizations.supportedLocales,
      home: Directionality(
        textDirection: TextDirection.ltr,
        child: Scaffold(
          body: TransportListContent(
            dataProvider: provider,
            onRouteTap: (_) {},
          ),
        ),
      ),
    ),
  );
  // Post-frame initial load + the staggered entrance animation.
  await tester.pumpAndSettle();
}

void main() {
  group('TransportListContent direction labels', () {
    testWidgets('AC1: both cards of a route show their own label', (
      tester,
    ) async {
      await _pump(tester, _FakeProvider([_villa(), _ensenada()]));

      expect(find.byType(TransportTile), findsNWidgets(2));
      expect(find.text('Ensenada → Villa El Salvador'), findsOneWidget);
      expect(find.text('Villa El Salvador → Ensenada'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AC2: a one-pattern route next to a two-way one keeps its '
        'headsign', (tester) async {
      final solo = _pattern(
        id: '9:0',
        shortName: '9',
        longName: 'Centro – Callao',
        directionId: 0,
        headsign: 'Callao',
      );
      await _pump(
        tester,
        _FakeProvider([solo, _villa(), _ensenada()]),
      );

      expect(find.text('Callao'), findsOneWidget);
      expect(find.text('Ensenada → Villa El Salvador'), findsOneWidget);
      expect(find.text('Villa El Salvador → Ensenada'), findsOneWidget);
    });

    testWidgets('AC5: typing "Minka" in the search box keeps both labels '
        '(the base filter matches the long name of both patterns)', (
      tester,
    ) async {
      final provider = _FakeProvider([
        _villa(),
        _ensenada(),
        _minka(),
        _jicamarca(),
      ]);
      await _pump(tester, provider);

      await tester.enterText(find.byType(TextField), 'Minka');
      await tester.pumpAndSettle();

      expect(find.byType(TransportTile), findsNWidgets(2));
      expect(find.text('Jicamarca → Minka'), findsOneWidget);
      expect(find.text('Minka → Jicamarca'), findsOneWidget);
    });

    testWidgets('AC5: a filter that leaves only the "Minka" card visible: it '
        'still reads "Jicamarca → Minka" (labels come from state.routes, not '
        'filteredRoutes)', (tester) async {
      final provider = _HeadsignFilterProvider([
        _villa(),
        _ensenada(),
        _minka(),
        _jicamarca(),
      ]);
      await _pump(tester, provider);
      expect(find.byType(TransportTile), findsNWidgets(4));

      await tester.enterText(find.byType(TextField), 'Minka');
      await tester.pumpAndSettle();

      expect(find.byType(TransportTile), findsOneWidget);
      expect(find.text('Jicamarca → Minka'), findsOneWidget);
      expect(find.text('Minka → Jicamarca'), findsNothing);
    });

    testWidgets('AC5: base filter hides the sibling (headsign not in the long '
        'name): the remaining card still reads "other → own"', (tester) async {
      const longName = 'Ensenada (Puente Piedra) – Villa El Salvador';
      final provider = _FakeProvider([
        _pattern(
          id: '1185:0',
          shortName: '1185',
          longName: longName,
          directionId: 0,
          headsign: 'Grifo 70',
        ),
        _pattern(
          id: '1185:1',
          shortName: '1185',
          longName: longName,
          directionId: 1,
          headsign: 'Paradero V.E.S.',
        ),
      ]);
      await _pump(tester, provider);
      expect(find.byType(TransportTile), findsNWidgets(2));

      await tester.enterText(find.byType(TextField), 'grifo');
      await tester.pumpAndSettle();

      expect(find.byType(TransportTile), findsOneWidget);
      expect(find.text('Paradero V.E.S. → Grifo 70'), findsOneWidget);
      expect(find.text('Grifo 70 → Paradero V.E.S.'), findsNothing);
    });

    testWidgets('AC5: a provider whose filteredRoutes are copies (same ids, '
        'new objects) keeps the labels', (tester) async {
      final provider = _CopyingFilterProvider([
        _villa(),
        _ensenada(),
        _minka(),
        _jicamarca(),
      ]);
      await _pump(tester, provider);
      expect(find.byType(TransportTile), findsNWidgets(4));

      await tester.enterText(find.byType(TextField), 'Ensenada');
      await tester.pumpAndSettle();

      expect(find.byType(TransportTile), findsNWidgets(2));
      expect(find.text('Ensenada → Villa El Salvador'), findsOneWidget);
      expect(find.text('Villa El Salvador → Ensenada'), findsOneWidget);
    });

    testWidgets('AC5 negative: a route whose sibling is absent from the whole '
        'feed gets no label even when visible', (tester) async {
      await _pump(tester, _FakeProvider([_minka()]));

      expect(find.byType(TransportTile), findsOneWidget);
      expect(find.text('Minka'), findsOneWidget);
      expect(find.textContaining('→'), findsNothing);
    });
  });
}
