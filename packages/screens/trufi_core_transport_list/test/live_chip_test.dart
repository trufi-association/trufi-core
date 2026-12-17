import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_transport_list/src/widgets/live_chip.dart';
import 'package:trufi_core_transport_list/trufi_core_transport_list.dart';

Future<void> _pump(WidgetTester tester, LiveChip chip) {
  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: TransportListLocalizations.localizationsDelegates,
      supportedLocales: TransportListLocalizations.supportedLocales,
      locale: const Locale('es'),
      home: Scaffold(body: Center(child: chip)),
    ),
  );
}

Color? _pillFill(WidgetTester tester) {
  final container = tester.widget<Container>(
    find.descendant(
      of: find.byType(LiveChip),
      matching: find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).border != null,
      ),
    ),
  );
  return (container.decoration! as BoxDecoration).color;
}

void main() {
  group('LiveChip', () {
    testWidgets('tap calls onTap once', (tester) async {
      var taps = 0;
      await _pump(tester, LiveChip(onTap: () => taps++));

      await tester.tap(find.byType(LiveChip));

      expect(taps, 1);
    });

    testWidgets('without onTap there is no button semantics', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, const LiveChip());

      await tester.tap(find.byType(LiveChip));

      expect(find.semantics.byFlag(SemanticsFlag.isButton), findsNothing);
      handle.dispose();
    });

    testWidgets('selected fills the pill solid green', (tester) async {
      await _pump(tester, LiveChip(selected: true, onTap: () {}));
      final selectedFill = _pillFill(tester);

      await _pump(tester, LiveChip(onTap: () {}));
      final unselectedFill = _pillFill(tester);

      expect(selectedFill, liveBusGreen);
      expect(unselectedFill, isNot(liveBusGreen));
    });

    testWidgets('semantics flag selected only when selected', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, LiveChip(selected: true, onTap: () {}));
      expect(find.semantics.byFlag(SemanticsFlag.isSelected), findsOneWidget);
      expect(find.semantics.byFlag(SemanticsFlag.isButton), findsOneWidget);

      await _pump(tester, LiveChip(onTap: () {}));
      expect(find.semantics.byFlag(SemanticsFlag.isSelected), findsNothing);
      handle.dispose();
    });

    testWidgets('tap target is at least 48 px tall', (tester) async {
      await _pump(tester, LiveChip(onTap: () {}));

      expect(tester.getSize(find.byType(LiveChip)).height, 48);
    });
  });
}
