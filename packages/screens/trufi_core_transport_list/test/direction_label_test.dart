import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_transport_list/trufi_core_transport_list.dart';

const _agency = 'E.T. Urbanos Los Chinos (ETUCHISA)';

/// One TransportRoute per OTP pattern, as the providers emit them.
TransportRoute _pattern({
  required String id,
  String agency = _agency,
  String shortName = '1185',
  String? longName = 'Ensenada (Puente Piedra) – Villa El Salvador',
  int? directionId,
  String? headsign,
}) => TransportRoute(
  id: id,
  code: id,
  name: shortName,
  shortName: shortName,
  longName: longName,
  agencyName: agency,
  headsign: headsign,
  directionId: directionId,
);

TransportRoute _ida() => _pattern(
  id: '1185:0',
  directionId: 0,
  headsign: 'Villa El Salvador',
);

TransportRoute _vuelta() => _pattern(
  id: '1185:1',
  directionId: 1,
  headsign: 'Ensenada',
);

void main() {
  group('directionLabels', () {
    test('AC1: two patterns, distinct headsigns -> "other → own" on each', () {
      final ida = _ida();
      final vuelta = _vuelta();

      final labels = directionLabels([ida, vuelta]);

      expect(labels[ida.id], 'Ensenada → Villa El Salvador');
      expect(labels[vuelta.id], 'Villa El Salvador → Ensenada');
      expect(labels.length, 2);
      expect(labels[ida.id], isNot(contains('←')));
    });

    test('AC1 mixed scripts: one Latin and one Arabic headsign keep the right '
        'arrow', () {
      final dir0 = _pattern(
        id: '5:0',
        shortName: '5',
        longName: 'Sanaa',
        directionId: 0,
        headsign: 'Sanaa Airport',
      );
      final dir1 = _pattern(
        id: '5:1',
        shortName: '5',
        longName: 'Sanaa',
        directionId: 1,
        headsign: 'صنعاء',
      );

      final labels = directionLabels([dir0, dir1]);

      expect(labels[dir0.id], 'صنعاء → Sanaa Airport');
      expect(labels[dir1.id], 'Sanaa Airport → صنعاء');
    });

    test('AC1 RTL: Arabic headsigns use a left arrow', () {
      const longName = 'صنعاء ⟵ الحديدة';
      final dir0 = _pattern(
        id: '3:0',
        agency: 'النقل',
        shortName: '3',
        longName: longName,
        directionId: 0,
        headsign: 'الحديدة',
      );
      final dir1 = _pattern(
        id: '3:1',
        agency: 'النقل',
        shortName: '3',
        longName: longName,
        directionId: 1,
        headsign: 'صنعاء',
      );

      final labels = directionLabels([dir0, dir1]);

      expect(labels[dir0.id], 'صنعاء ← الحديدة');
      expect(labels[dir1.id], 'الحديدة ← صنعاء');
      expect(labels.length, 2);
    });

    test('AC1: the order of the list does not change the labels', () {
      final ida = _ida();
      final vuelta = _vuelta();

      final labels = directionLabels([vuelta, ida]);

      expect(labels[ida.id], 'Ensenada → Villa El Salvador');
      expect(labels[vuelta.id], 'Villa El Salvador → Ensenada');
    });

    test('AC1: route 1481 (Jicamarca / Minka) with unrelated routes in '
        'between', () {
      final minka = _pattern(
        id: '1481:0',
        shortName: '1481',
        longName: 'Jicamarca (S.J.L.) – Minka (Callao)',
        directionId: 0,
        headsign: 'Minka',
      );
      final other = _pattern(
        id: '9:0',
        shortName: '9',
        longName: 'Otra',
        directionId: 0,
        headsign: 'Centro',
      );
      final jicamarca = _pattern(
        id: '1481:1',
        shortName: '1481',
        longName: 'Jicamarca (S.J.L.) – Minka (Callao)',
        directionId: 1,
        headsign: 'Jicamarca',
      );

      final labels = directionLabels([minka, other, jicamarca]);

      expect(labels[minka.id], 'Jicamarca → Minka');
      expect(labels[jicamarca.id], 'Minka → Jicamarca');
      expect(labels.containsKey(other.id), isFalse);
    });

    test('AC1: same shortName and longName under another agency is another '
        'route (no label across agencies)', () {
      final ida = _ida();
      final vueltaOtraEmpresa = _pattern(
        id: 'x:1',
        agency: 'Otra empresa',
        directionId: 1,
        headsign: 'Ensenada',
      );

      final labels = directionLabels([ida, vueltaOtraEmpresa]);

      expect(labels, isEmpty);
    });

    test('AC2: a single pattern gets no entry (keeps its headsign)', () {
      final solo = _ida();

      final labels = directionLabels([solo]);

      expect(labels.containsKey(solo.id), isFalse);
      expect(solo.headsign, 'Villa El Salvador');
    });

    test('AC2: empty input gives an empty map', () {
      expect(directionLabels(const []), isEmpty);
    });

    test('AC3: the same headsign both ways -> no label', () {
      final a = _pattern(id: 'a', directionId: 0, headsign: 'Circular');
      final b = _pattern(id: 'b', directionId: 1, headsign: 'Circular');

      expect(directionLabels([a, b]), isEmpty);
    });

    test('AC3: an empty headsign in one direction -> no label', () {
      final a = _pattern(id: 'a', directionId: 0, headsign: '');
      final b = _pattern(id: 'b', directionId: 1, headsign: 'Ensenada');

      expect(directionLabels([a, b]), isEmpty);
      expect(directionLabels([b, a]), isEmpty);
    });

    test('AC3: a null headsign in one direction -> no label', () {
      final a = _pattern(id: 'a', directionId: 0, headsign: null);
      final b = _pattern(id: 'b', directionId: 1, headsign: 'Ensenada');

      expect(directionLabels([a, b]), isEmpty);
    });

    test('AC3: a null directionId -> no label', () {
      final a = _pattern(id: 'a', directionId: null, headsign: 'Villa');
      final b = _pattern(id: 'b', directionId: 1, headsign: 'Ensenada');

      expect(directionLabels([a, b]), isEmpty);
    });

    test('AC3: both patterns on the same directionId -> no label', () {
      final a = _pattern(id: 'a', directionId: 0, headsign: 'Villa');
      final b = _pattern(id: 'b', directionId: 0, headsign: 'Ensenada');

      expect(directionLabels([a, b]), isEmpty);
    });

    test('AC4: three patterns (branches) of one route -> no label on any', () {
      final ida = _ida();
      final vuelta = _vuelta();
      final ramal = _pattern(
        id: '1185:0b',
        directionId: 0,
        headsign: 'Ramal Pachacútec',
      );

      expect(directionLabels([ida, vuelta, ramal]), isEmpty);
    });

    test('AC4: a branched route does not stop a neighbouring two-way route '
        'from being labelled', () {
      final ida = _ida();
      final vuelta = _vuelta();
      final ramal = _pattern(
        id: '1185:0b',
        directionId: 0,
        headsign: 'Ramal Pachacútec',
      );
      final minka = _pattern(
        id: '1481:0',
        shortName: '1481',
        longName: 'Jicamarca (S.J.L.) – Minka (Callao)',
        directionId: 0,
        headsign: 'Minka',
      );
      final jicamarca = _pattern(
        id: '1481:1',
        shortName: '1481',
        longName: 'Jicamarca (S.J.L.) – Minka (Callao)',
        directionId: 1,
        headsign: 'Jicamarca',
      );

      final labels = directionLabels([ida, vuelta, ramal, minka, jicamarca]);

      expect(labels.containsKey(ida.id), isFalse);
      expect(labels.containsKey(vuelta.id), isFalse);
      expect(labels.containsKey(ramal.id), isFalse);
      expect(labels[minka.id], 'Jicamarca → Minka');
      expect(labels[jicamarca.id], 'Minka → Jicamarca');
    });
  });
}
