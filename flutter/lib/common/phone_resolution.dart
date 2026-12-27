// SMASH-IT-OUT fork: phone-friendly screen sizes for the PC (Smash, 27 Dec 2026:
// "a custom resolution to make it easier to navigate desktop when using phone ...
// even if it means adjusting desktop to be portrait on source machine and also an
// option for 4:3").
//
// The PC can only show sizes its monitor supports. A portrait size is one of those
// sizes turned on its side: the PC turns its screen (Windows display orientation)
// and puts it back when the phone disconnects. Pure Dart, no Flutter, so it can be
// tested on its own (flutter/test/phone_resolution_test.dart).

class PhoneSize {
  final int width;
  final int height;
  const PhoneSize(this.width, this.height);

  bool get isPortrait => height > width;
  bool get isFourThree {
    final a = width > height ? width : height;
    final b = width > height ? height : width;
    return b > 0 && a * 3 == b * 4;
  }

  double get aspect => height == 0 ? 0 : width / height;
  int get longSide => width > height ? width : height;
  String get label => '${width}x$height';

  @override
  bool operator ==(Object other) =>
      other is PhoneSize && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => label;
}

/// Every size the PC can show: its own list, plus each landscape size turned to
/// portrait (and each portrait size turned to landscape, for a portrait monitor).
List<PhoneSize> allPhoneSizes(List<PhoneSize> supported) {
  final out = <PhoneSize>[];
  for (final s in supported) {
    for (final c in [s, PhoneSize(s.height, s.width)]) {
      if (c.width > 0 && c.height > 0 && !out.contains(c)) out.add(c);
    }
  }
  out.sort((a, b) => a.width != b.width
      ? a.width.compareTo(b.width)
      : a.height.compareTo(b.height));
  return out;
}

/// The size that best fits a phone screen of [phoneWidth] x [phoneHeight] (as it is
/// held now): the nearest shape, then a long side near 1600 pixels, which keeps the
/// PC's text big enough to read and tap on a phone.
PhoneSize? fitPhone(List<PhoneSize> supported, double phoneWidth, double phoneHeight) {
  if (phoneWidth <= 0 || phoneHeight <= 0) return null;
  final want = phoneWidth / phoneHeight;
  final all = allPhoneSizes(supported)
      .where((s) => (s.isPortrait == (phoneHeight > phoneWidth)) || s.width == s.height)
      .toList();
  if (all.isEmpty) return null;
  double diff(PhoneSize s) => (s.aspect - want).abs() / want;
  final best = all.map(diff).reduce((a, b) => a < b ? a : b);
  final close = all.where((s) => diff(s) <= best + 0.05).toList();
  close.sort((a, b) =>
      (a.longSide - 1600).abs().compareTo((b.longSide - 1600).abs()));
  return close.first;
}

/// Portrait sizes (the PC turns its screen), largest last, long side 1024 or more.
List<PhoneSize> portraitSizes(List<PhoneSize> supported) => allPhoneSizes(supported)
    .where((s) => s.isPortrait && s.longSide >= 1024)
    .toList();

/// 4:3 sizes, landscape and portrait (3:4).
List<PhoneSize> fourThreeSizes(List<PhoneSize> supported) =>
    allPhoneSizes(supported).where((s) => s.isFourThree).toList();

/// A typed custom size ("1080x1920", "1080 x 1920", "1080*1920"), or null.
PhoneSize? parsePhoneSize(String text) {
  final m = RegExp(r'^\s*(\d{3,5})\s*[xX*×,]\s*(\d{3,5})\s*$').firstMatch(text);
  if (m == null) return null;
  final w = int.parse(m.group(1)!);
  final h = int.parse(m.group(2)!);
  if (w < 320 || h < 320 || w > 16384 || h > 16384) return null;
  return PhoneSize(w, h);
}
