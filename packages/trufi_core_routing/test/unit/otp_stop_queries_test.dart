import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';

/// The fields of every `stop { ... }` block of a GraphQL query (stop blocks
/// hold no nested braces).
List<List<String>> _stopBlocks(String query) => [
  for (final match in RegExp(r'\bstop\s*\{([^}]*)\}').allMatches(query))
    match.group(1)!.split(RegExp(r'\s+')).where((f) => f.isNotEmpty).toList(),
];

void main() {
  test('otp28PlanQuery asks code and desc in the from, to and intermediate '
      'stop blocks', () {
    final blocks = _stopBlocks(otp28PlanQuery);

    // legs.from, legs.to and legs.intermediatePlaces.
    expect(blocks, hasLength(3));
    for (final fields in blocks) {
      expect(fields, containsAll(['code', 'desc']));
    }
  });

  test('patternById asks code and desc in its stops block', () {
    final match = RegExp(r'\bstops\s*\{([^}]*)\}').firstMatch(patternById);

    expect(match, isNotNull);
    final fields = match!.group(1)!.split(RegExp(r'\s+'));
    expect(fields, containsAll(['code', 'desc']));
  });
}
