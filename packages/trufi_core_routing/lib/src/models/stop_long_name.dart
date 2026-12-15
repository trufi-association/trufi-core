/// The descriptive name of a stop, or null when it has none worth showing.
///
/// Only feeds that publish both a stop code and a description use the
/// description as a long name; others fill it with technical data.
String? stopLongName({required String name, String? code, String? desc}) {
  final trimmedDesc = desc?.trim();
  if (code == null || code.trim().isEmpty) return null;
  if (trimmedDesc == null || trimmedDesc.isEmpty) return null;
  if (_normalize(trimmedDesc) == _normalize(name)) return null;
  return trimmedDesc;
}

String _normalize(String text) =>
    text.replaceAll(RegExp(r'\s+'), '').toLowerCase();
