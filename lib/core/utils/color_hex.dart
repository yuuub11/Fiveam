import 'dart:ui';

/// Stored colour text: "#rrggbb" (lower case, no alpha).
String colorToHex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

final _hex6 = RegExp(r'^[0-9a-fA-F]{6}$');

/// Opaque colour from "#rrggbb", "rrggbb" or "aarrggbb" (the alpha is
/// dropped). Null when [hex] is not a colour.
Color? colorFromHex(String? hex) {
  if (hex == null) return null;
  var h = hex.trim().replaceAll('#', '');
  if (h.length == 8) h = h.substring(2);
  // Hex digits only: int.tryParse would also take "-12345".
  if (!_hex6.hasMatch(h)) return null;
  final v = int.tryParse(h, radix: 16);
  return v == null ? null : Color(0xFF000000 | v);
}
