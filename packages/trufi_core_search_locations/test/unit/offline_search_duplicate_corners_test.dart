import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_search_locations/trufi_core_search_locations.dart';

/// rootBundle caches a string per key, so each index gets its own key.
var _assetCount = 0;

/// The latitude [meters] north of [lat], measured as the service measures.
double _northOf(double lat, double meters) => const Distance(
  roundResult: false,
).offset(LatLng(lat, -77.0361), meters, 0).latitude;

/// A `search.json` in the exporter's json-compact shape. A street is
/// `[name, alternativeNames, [lon, lat], region]`, a junction
/// `[otherRef, [lon, lat]]`.
Map<String, dynamic> _index({
  required Map<String, List<Object?>> streets,
  required Map<String, List<Object?>> junctions,
}) => {'streets': streets, 'streetJunctions': junctions};

List<Object?> _street(String name, String? region) => [
  name,
  <String>[],
  [-77.0, -12.0],
  region,
];

List<Object?> _corner(String other, double lon, double lat) => [
  other,
  [lon, lat],
];

void _serve(String assetPath, Map<String, dynamic> json) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler('flutter/assets', (message) async {
        final key = utf8.decode(message!.buffer.asUint8List());
        if (key != assetPath) return null;
        return utf8.encoder.convert(jsonEncode(json)).buffer.asByteData();
      });
}

Future<List<SearchLocation>> _junctionsOf(
  Map<String, dynamic> json,
  String streetRef, {
  double? radius,
}) async {
  final assetPath = 'assets/search/duplicate_corners_${_assetCount++}.json';
  _serve(assetPath, json);
  final service = radius == null
      ? OfflineSearchDataService(assetPath: assetPath)
      : OfflineSearchDataService(
          assetPath: assetPath,
          junctionMergeRadiusMeters: radius,
        );
  addTearDown(service.dispose);
  return service.junctionsOf(streetRef);
}

Future<List<SearchLocation>> _search(
  Map<String, dynamic> json,
  String query, {
  int limitPerCategory = 5,
  double? radius,
}) async {
  final assetPath = 'assets/search/duplicate_corners_${_assetCount++}.json';
  _serve(assetPath, json);
  final service = radius == null
      ? OfflineSearchDataService(
          assetPath: assetPath,
          limitPerCategory: limitPerCategory,
        )
      : OfflineSearchDataService(
          assetPath: assetPath,
          limitPerCategory: limitPerCategory,
          junctionMergeRadiusMeters: radius,
        );
  addTearDown(service.dispose);
  return service.search(query);
}

Iterable<SearchLocation> _junctionRows(List<SearchLocation> rows) =>
    rows.where((r) => r.id.startsWith('junction:'));

/// Argentina and Faucett, each split in two municipalities, as in issue 24.
Map<String, dynamic> _argentinaFaucettIndex() => _index(
  streets: {
    's2579': _street('Avenida República de Argentina', 'Callao'),
    's2580': _street(
      'Avenida República de Argentina',
      'Carmen de La Legua-Reynoso',
    ),
    's1330': _street('Avenida Elmer Faucett', 'Callao'),
    's1331': _street('Avenida Elmer Faucett', 'Carmen de La Legua-Reynoso'),
  },
  junctions: {
    's2579': [
      _corner('s1330', -77.0983034, -12.0484579),
      _corner('s1331', -77.0983084, -12.0483761),
    ],
    's2580': [_corner('s1331', -77.0983084, -12.0483761)],
    's1330': [_corner('s2579', -77.0983034, -12.0484579)],
    's1331': [
      _corner('s2579', -77.0983084, -12.0483761),
      _corner('s2580', -77.0983084, -12.0483761),
    ],
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('search «a y b»', () {
    test('returns one row for Argentina y Faucett', () async {
      final rows = await _search(
        _argentinaFaucettIndex(),
        'argentina y faucett',
      );

      final junctions = _junctionRows(rows).toList();
      expect(junctions.map((r) => r.id), ['junction:s2579:s1330']);
      expect(junctions.single.address, 'Callao / Carmen de La Legua-Reynoso');
    });

    test('returns one row for Faucett y Argentina', () async {
      final rows = await _search(
        _argentinaFaucettIndex(),
        'faucett y argentina',
      );

      final junctions = _junctionRows(rows).toList();
      expect(junctions.map((r) => r.id), ['junction:s1330:s2579']);
      expect(junctions.single.address, 'Callao / Carmen de La Legua-Reynoso');
    });

    test('returns one row for Grau y Huánuco', () async {
      const point = [-77.0301, -12.0612];
      final rows = await _search(
        _index(
          streets: {
            's796': _street('Avenida Almirante Miguel Grau', 'La Victoria'),
            's797': _street('Avenida Almirante Miguel Grau', 'Lima'),
            's14217': _street('Jirón Huánuco', 'La Victoria'),
            's14218': _street('Jirón Huánuco', 'Lima'),
          },
          junctions: {
            's796': [_corner('s14217', point[0], point[1])],
            's797': [
              _corner('s14217', point[0], point[1]),
              _corner('s14218', point[0], point[1]),
            ],
          },
        ),
        'grau y huanuco',
      );

      expect(_junctionRows(rows), hasLength(1));
    });

    test('returns one row for Grau y Junín', () async {
      const point = [-77.0285, -12.0630];
      final rows = await _search(
        _index(
          streets: {
            's794': _street('Avenida Almirante Miguel Grau', 'El Agustino'),
            's797': _street('Avenida Almirante Miguel Grau', 'Lima'),
            's14603': _street('Jirón Junín', 'El Agustino'),
            's14606': _street('Jirón Junín', 'Lima'),
          },
          junctions: {
            's794': [
              _corner('s14603', point[0], point[1]),
              _corner('s14606', point[0], point[1]),
            ],
            's797': [
              _corner('s14603', point[0], point[1]),
              _corner('s14606', point[0], point[1]),
            ],
          },
        ),
        'grau y junin',
      );

      expect(_junctionRows(rows), hasLength(1));
    });

    test('keeps Lucanas and Prolongación Lucanas at one point', () async {
      final rows = await _search(
        _index(
          streets: {
            's796': _street('Avenida Almirante Miguel Grau', 'La Victoria'),
            's2120': _street('Avenida Lucanas', 'La Victoria'),
            's2200': _street('Jirón Prolongación Lucanas', 'La Victoria'),
          },
          junctions: {
            's796': [
              _corner('s2120', -77.0361, -12.0577),
              _corner('s2200', -77.0361, -12.0577),
            ],
          },
        ),
        'grau y lucanas',
      );

      expect(_junctionRows(rows), hasLength(2));
    });

    test('returns only streets for a query without a separator', () async {
      final rows = await _search(_argentinaFaucettIndex(), 'argentina');

      expect(rows, isNotEmpty);
      expect(rows.every((r) => r.id.startsWith('street:')), isTrue);
    });

    test('answers a query over thousands of corner rows', () async {
      const streetCount = 3000;
      const distinctNames = 5;
      final rows = await _search(
        _index(
          streets: {
            'a': _street('Avenida Uno', 'Lima'),
            for (var i = 0; i < streetCount; i++)
              's$i': _street('Jirón Dos ${i % distinctNames}', 'Lima'),
          },
          junctions: {
            'a': [
              for (var i = 0; i < streetCount; i++)
                _corner('s$i', -77.0 + i * 0.001, -12.0),
            ],
          },
        ),
        'uno y dos',
      );

      expect(_junctionRows(rows), isNotEmpty);
    });
  });

  group('limit', () {
    test('counts merged corners, not raw rows', () async {
      final rows = await _search(
        _index(
          streets: {
            's1': _street('Avenida Uno', 'Lima'),
            's2': _street('Jirón Dos', 'La Victoria'),
            's3': _street('Jirón Dos', 'Lima'),
            's4': _street('Jirón Tres', 'Lima'),
          },
          junctions: {
            's1': [
              _corner('s2', -77.0361, -12.0577),
              _corner('s3', -77.0361, -12.0577),
              _corner('s4', -77.0300, -12.0600),
            ],
          },
        ),
        'uno y j',
        limitPerCategory: 2,
      );

      expect(_junctionRows(rows).map((r) => r.id), [
        'junction:s1:s2',
        'junction:s1:s4',
      ]);
    });
  });

  group('merge radius 0 (no merging)', () {
    test('junctionsOf lists one row per entry, even at one point', () async {
      final rows = await _junctionsOf(
        _index(
          streets: {
            's797': _street('Avenida Almirante Miguel Grau', 'Lima'),
            's14217': _street('Jirón Huánuco', 'La Victoria'),
            's14218': _street('Jirón Huánuco', 'Lima'),
          },
          junctions: {
            's797': [
              _corner('s14217', -77.0301, -12.0612),
              _corner('s14218', -77.0301, -12.0612),
            ],
          },
        ),
        's797',
        radius: 0,
      );

      expect(rows.map((r) => r.id), [
        'junction:s797:s14217',
        'junction:s797:s14218',
      ]);
      expect(rows.map((r) => r.address), ['Lima / La Victoria', 'Lima']);
    });

    test('search lists every Argentina y Faucett entry pair', () async {
      final rows = await _search(
        _argentinaFaucettIndex(),
        'argentina y faucett',
        radius: 0,
      );

      expect(_junctionRows(rows).map((r) => r.id), [
        'junction:s2579:s1330',
        'junction:s2579:s1331',
        'junction:s2580:s1331',
      ]);
    });
  });

  group('junctionsOf', () {
    test(
      'lists a corner once when the crossing street is split in two',
      () async {
        const point = [-77.0361, -12.0577];
        final rows = await _junctionsOf(
          _index(
            streets: {
              's797': _street('Avenida Almirante Miguel Grau', 'Lima'),
              's14217': _street('Jirón Huánuco', 'La Victoria'),
              's14218': _street('Jirón Huánuco', 'Lima'),
              's14603': _street('Jirón Junín', 'El Agustino'),
              's14606': _street('Jirón Junín', 'Lima'),
              's2120': _street('Avenida Lucanas', 'La Victoria'),
              's2121': _street('Avenida Lucanas', 'Lima'),
            },
            junctions: {
              's797': [
                _corner('s14217', -77.0301, -12.0612),
                _corner('s14218', -77.0301, -12.0612),
                _corner('s14603', -77.0285, -12.0630),
                _corner('s14606', -77.0285, -12.0630),
                _corner('s2120', point[0], point[1]),
                _corner('s2121', point[0], point[1]),
              ],
            },
          ),
          's797',
        );

        expect(rows.map((r) => r.displayName), [
          'Avenida Almirante Miguel Grau & Jirón Huánuco',
          'Avenida Almirante Miguel Grau & Jirón Junín',
          'Avenida Almirante Miguel Grau & Avenida Lucanas',
        ]);
      },
    );

    test(
      'names every municipality of a merged corner in the subtitle',
      () async {
        final rows = await _junctionsOf(
          _index(
            streets: {
              's797': _street('Avenida Almirante Miguel Grau', 'Lima'),
              's14217': _street('Jirón Huánuco', 'La Victoria'),
              's14218': _street('Jirón Huánuco', 'Lima'),
              's14603': _street('Jirón Junín', 'El Agustino'),
              's14606': _street('Jirón Junín', 'Lima'),
            },
            junctions: {
              's797': [
                _corner('s14217', -77.0301, -12.0612),
                _corner('s14218', -77.0301, -12.0612),
                _corner('s14603', -77.0285, -12.0630),
                _corner('s14606', -77.0285, -12.0630),
              ],
            },
          ),
          's797',
        );

        expect(rows.map((r) => r.address), [
          'Lima / La Victoria',
          'Lima / El Agustino',
        ]);
      },
    );

    test('merges two split streets 9 m apart into the first corner', () async {
      const first = [-77.0983034, -12.0484579];
      final rows = await _junctionsOf(
        _index(
          streets: {
            's2579': _street('Avenida República de Argentina', 'Callao'),
            's2580': _street(
              'Avenida República de Argentina',
              'Carmen de La Legua-Reynoso',
            ),
            's1330': _street('Avenida Elmer Faucett', 'Callao'),
            's1331': _street(
              'Avenida Elmer Faucett',
              'Carmen de La Legua-Reynoso',
            ),
            's9': _street('Calle Sin Relación', 'Callao'),
          },
          junctions: {
            's2579': [
              _corner('s1330', first[0], first[1]),
              _corner('s1331', -77.0983084, -12.0483761),
              _corner('s9', -77.0900, -12.0400),
            ],
          },
        ),
        's2579',
      );

      expect(rows.map((r) => r.id), [
        'junction:s2579:s1330',
        'junction:s2579:s9',
      ]);
      expect(rows.first.latitude, first[1]);
      expect(rows.first.longitude, first[0]);
      expect(rows.first.address, 'Callao / Carmen de La Legua-Reynoso');
    });

    test('keeps two corners of different names at the same point', () async {
      final rows = await _junctionsOf(
        _index(
          streets: {
            's796': _street('Avenida Almirante Miguel Grau', 'La Victoria'),
            's2120': _street('Avenida Lucanas', 'La Victoria'),
            's2200': _street('Jirón Prolongación Lucanas', 'La Victoria'),
          },
          junctions: {
            's796': [
              _corner('s2120', -77.0361, -12.0577),
              _corner('s2200', -77.0361, -12.0577),
            ],
          },
        ),
        's796',
      );

      expect(rows, hasLength(2));
    });

    test('keeps two same-named corners 60 m apart', () async {
      const lat = -12.0577;
      final rows = await _junctionsOf(
        _index(
          streets: {
            's1': _street('Avenida Uno', 'Lima'),
            's2': _street('Jirón Dos', 'Lima'),
            's3': _street('Jirón Dos', 'Lima'),
          },
          junctions: {
            's1': [
              _corner('s2', -77.0361, lat),
              _corner('s3', -77.0361, _northOf(lat, 60)),
            ],
          },
        ),
        's1',
      );

      expect(rows, hasLength(2));
    });

    test('merges at 49 m and keeps apart at 51 m (radius 50)', () async {
      const lat = -12.0577;
      Map<String, dynamic> indexWithGap(double meters) => _index(
        streets: {
          's1': _street('Avenida Uno', 'Lima'),
          's2': _street('Jirón Dos', 'Lima'),
          's3': _street('Jirón Dos', 'Lima'),
        },
        junctions: {
          's1': [
            _corner('s2', -77.0361, lat),
            _corner('s3', -77.0361, _northOf(lat, meters)),
          ],
        },
      );

      final at49 = await _junctionsOf(indexWithGap(49), 's1');
      final at51 = await _junctionsOf(indexWithGap(51), 's1');

      expect((at49.length, at51.length), (1, 2));
    });

    test('keeps the Paseo de la República corners 72.8 m apart', () async {
      const lat = -12.0577;
      final rows = await _junctionsOf(
        _index(
          streets: {
            's796': _street('Avenida Almirante Miguel Grau', 'La Victoria'),
            's797': _street('Avenida Almirante Miguel Grau', 'Lima'),
            's2418': _street('Paseo de la República', 'La Victoria'),
            's2419': _street('Paseo de la República', 'Lima'),
          },
          junctions: {
            's796': [
              _corner('s2418', -77.0361, lat),
              _corner('s2419', -77.0361, _northOf(lat, 72.8)),
            ],
          },
        ),
        's796',
      );

      expect(rows, hasLength(2));
    });

    test('does not chain corners through later members', () async {
      const lat = -12.0577;
      final rows = await _junctionsOf(
        _index(
          streets: {
            's1': _street('Avenida Uno', 'Lima'),
            's2': _street('Jirón Dos', 'Lima'),
            's3': _street('Jirón Dos', 'Lima'),
            's4': _street('Jirón Dos', 'Lima'),
          },
          junctions: {
            's1': [
              _corner('s2', -77.0361, lat),
              _corner('s3', -77.0361, _northOf(lat, 40)),
              _corner('s4', -77.0361, _northOf(lat, 80)),
            ],
          },
        ),
        's1',
      );

      expect(rows.map((r) => r.id), ['junction:s1:s2', 'junction:s1:s4']);
    });

    test('takes the subtitle from the one region a merged corner has', () async {
      final rows = await _junctionsOf(
        _index(
          streets: {
            's1': _street('Avenida Uno', null),
            's2': _street('Jirón Dos', null),
            's3': _street('Jirón Dos', 'Lima'),
          },
          junctions: {
            's1': [
              _corner('s2', -77.0361, -12.0577),
              _corner('s3', -77.0361, -12.0577),
            ],
          },
        ),
        's1',
      );

      expect(rows.map((r) => r.address), ['Lima']);
    });

    test('has no subtitle when a merged corner has no region', () async {
      final rows = await _junctionsOf(
        _index(
          streets: {
            's1': _street('Avenida Uno', null),
            's2': _street('Jirón Dos', null),
            's3': _street('Jirón Dos', null),
          },
          junctions: {
            's1': [
              _corner('s2', -77.0361, -12.0577),
              _corner('s3', -77.0361, -12.0577),
            ],
          },
        ),
        's1',
      );

      expect(rows.map((r) => (r.id, r.address)), [('junction:s1:s2', null)]);
    });

    test('keeps order and every row on an index without regions', () async {
      final rows = await _junctionsOf(
        _index(
          streets: {
            's1': [
              'Avenida Uno',
              <String>[],
              [-77.0, -12.0],
            ],
            's2': [
              'Jirón Dos',
              <String>[],
              [-77.0, -12.0],
            ],
            's3': [
              'Jirón Tres',
              <String>[],
              [-77.0, -12.0],
            ],
          },
          junctions: {
            's1': [
              _corner('s3', -77.0361, -12.0577),
              _corner('s2', -77.0300, -12.0600),
            ],
          },
        ),
        's1',
      );

      expect(rows.map((r) => (r.id, r.address)), [
        ('junction:s1:s3', null),
        ('junction:s1:s2', null),
      ]);
    });

    test('keeps a 9 m pair apart with a 5 m merge radius', () async {
      final rows = await _junctionsOf(
        _index(
          streets: {
            's2579': _street('Avenida República de Argentina', 'Callao'),
            's1330': _street('Avenida Elmer Faucett', 'Callao'),
            's1331': _street(
              'Avenida Elmer Faucett',
              'Carmen de La Legua-Reynoso',
            ),
          },
          junctions: {
            's2579': [
              _corner('s1330', -77.0983034, -12.0484579),
              _corner('s1331', -77.0983084, -12.0483761),
            ],
          },
        ),
        's2579',
        radius: 5,
      );

      expect(rows, hasLength(2));
    });
  });
}
