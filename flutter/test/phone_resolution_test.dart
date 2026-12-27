// SMASH-IT-OUT fork: phone-friendly screen sizes (lib/common/phone_resolution.dart).
import 'package:flutter_hbb/common/phone_resolution.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const sup = [
    PhoneSize(1920, 1080),
    PhoneSize(1600, 900),
    PhoneSize(1280, 720),
    PhoneSize(1024, 768),
    PhoneSize(1600, 1200),
    PhoneSize(800, 600),
  ];

  test('every landscape size can also be turned to portrait', () {
    final all = allPhoneSizes(sup);
    expect(all, contains(const PhoneSize(1080, 1920)));
    expect(all, contains(const PhoneSize(768, 1024)));
    expect(all.length, 12);
  });

  test('fits the phone as it is held', () {
    expect(fitPhone(sup, 412, 915), const PhoneSize(900, 1600));
    expect(fitPhone(sup, 915, 412), const PhoneSize(1600, 900));
    expect(fitPhone(const [], 1, 2), isNull);
  });

  test('portrait and 4:3 lists', () {
    expect(portraitSizes(sup).every((s) => s.isPortrait && s.longSide >= 1024),
        isTrue);
    expect(portraitSizes(sup), isNot(contains(const PhoneSize(600, 800))));
    final ft = fourThreeSizes(sup);
    expect(ft, containsAll(const [PhoneSize(1024, 768), PhoneSize(768, 1024)]));
    expect(ft, isNot(contains(const PhoneSize(1920, 1080))));
  });

  test('custom size text', () {
    expect(parsePhoneSize(' 1080 x 1920 '), const PhoneSize(1080, 1920));
    expect(parsePhoneSize('1080×1920'), const PhoneSize(1080, 1920));
    expect(parsePhoneSize('10x10'), isNull);
    expect(parsePhoneSize('abc'), isNull);
  });
}
