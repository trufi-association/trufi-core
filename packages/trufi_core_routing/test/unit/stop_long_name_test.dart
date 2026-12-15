import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';

void main() {
  group('stopLongName', () {
    test('returns_desc_when_code_and_desc_are_present', () {
      expect(
        stopLongName(name: 'Plaza', code: 'A1', desc: 'Av. Principal'),
        'Av. Principal',
      );
    });

    test('returns_trimmed_desc', () {
      expect(
        stopLongName(name: 'Plaza', code: 'A1', desc: '  Av. Principal \n'),
        'Av. Principal',
      );
    });

    test('returns_null_when_desc_equals_name_ignoring_case', () {
      expect(stopLongName(name: 'Plaza', code: 'A1', desc: 'PLAZA'), isNull);
    });

    test('returns_null_when_desc_equals_name_ignoring_spaces', () {
      expect(
        stopLongName(name: 'Plaza  Mayor', code: 'A1', desc: ' plaza mayor '),
        isNull,
      );
    });

    test('returns_null_when_desc_is_whitespace_only', () {
      expect(stopLongName(name: 'Plaza', code: 'A1', desc: '  \t '), isNull);
    });

    test('returns_null_when_code_is_whitespace_only', () {
      expect(stopLongName(name: 'Plaza', code: '  ', desc: 'Av.'), isNull);
    });

    test('returns_null_when_only_code_is_present', () {
      expect(stopLongName(name: 'Plaza', code: 'A1'), isNull);
    });

    test('returns_null_when_only_desc_is_present', () {
      expect(stopLongName(name: 'Plaza', desc: 'Av. Principal'), isNull);
    });

    test('returns_null_when_code_and_desc_are_null', () {
      expect(stopLongName(name: 'Plaza'), isNull);
    });

    test('returns_null_for_cochabamba_desc_without_code', () {
      expect(
        stopLongName(
          name: 'Parada',
          desc: '21(0-1-109-11-111-112-113-115-120-13-16-2-3-6-71-77-78-79-8-',
        ),
        isNull,
      );
    });

    test('returns_null_for_sanaa_desc_without_code', () {
      expect(
        stopLongName(name: 'Stop', desc: '3(18800489-18800583-20046722)'),
        isNull,
      );
    });

    test('returns_null_for_trujillo_desc_without_code', () {
      expect(stopLongName(name: 'Stop', desc: '3(0-32-33)'), isNull);
    });

    test('returns_null_for_arequipa_desc_without_code', () {
      expect(
        stopLongName(name: 'Stop', desc: '9(17445532-17445672-17515510-'),
        isNull,
      );
    });

    test('returns_null_for_bogota_and_buenos_aires_code_with_empty_desc', () {
      expect(stopLongName(name: 'Stop', code: '8142', desc: ''), isNull);
      expect(stopLongName(name: 'Stop', code: '43594'), isNull);
    });

    test('returns_null_for_atu_desc_without_code', () {
      expect(stopLongName(name: 'ATU', desc: 'BELLAVISTA'), isNull);
    });

    test('returns_desc_for_aemus_stop', () {
      expect(
        stopLongName(
          name: 'OBE_NDU',
          code: '1.OBE_NDU',
          desc: 'AV. O. BENAVIDES - AV. N. DUEÑAS',
        ),
        'AV. O. BENAVIDES - AV. N. DUEÑAS',
      );
    });
  });
}
