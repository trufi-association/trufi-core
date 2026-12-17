import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_transport_list/src/widgets/live_chip.dart';
import 'package:trufi_core_transport_list/trufi_core_transport_list.dart';

Future<void> _pump(WidgetTester tester, Widget chip) {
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
  final ink = tester.widget<Ink>(
    find.descendant(of: find.byType(LiveChip), matching: find.byType(Ink)),
  );
  return (ink.decoration! as BoxDecoration).color;
}

void main() {
  group('LiveChip', () {
    testWidgets('tap calls onTap once', (tester) async {
      var taps = 0;
      await _pump(tester, LiveChip(onTap: () => taps++));

      await tester.tap(find.byType(LiveChip));

      expect(taps, 1);
    });

    testWidgets('without onTap the tap reaches the parent', (tester) async {
      var parentTaps = 0;
      await _pump(
        tester,
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => parentTaps++,
          child: const LiveChip(),
        ),
      );

      await tester.tap(find.byType(LiveChip));

      expect(parentTaps, 1);
    });

    testWidgets('without onTap there is no button semantics', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, const LiveChip());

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

    testWidgets('has its own semantics node beside the count label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('3 routes'),
            LiveChip(onTap: () {}),
          ],
        ),
      );

      final chipNode = tester.getSemantics(find.byType(LiveChip));
      final labelNode = tester.getSemantics(find.text('3 routes'));

      expect(chipNode.id, isNot(labelNode.id));
      expect(chipNode.label, isNot(contains('3 routes')));
      expect(labelNode.label, isNot(contains('Live')));
      expect(labelNode.flagsCollection.isButton, isFalse);
      handle.dispose();
    });

    testWidgets('keeps the height of the plain label', (tester) async {
      await _pump(tester, const LiveChip());
      final plain = tester.getSize(find.byType(LiveChip)).height;

      await _pump(tester, LiveChip(onTap: () {}));

      expect(tester.getSize(find.byType(LiveChip)).height, plain);
    });
  });
}
