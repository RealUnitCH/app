import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:realunit_wallet/packages/utils/fiat_amount.dart';
import 'package:realunit_wallet/packages/utils/group_swiss_digits.dart';

void main() {
  group('chargedFiatAmount', () {
    // Quote requests snap to Rappen, never to whole francs.
    test('keeps a dot decimal at Rappen precision (300.75 → 300.75)', () {
      expect(chargedFiatAmount('300.75'), 300.75);
    });

    test('normalises a comma decimal (300,75 → 300.75)', () {
      expect(chargedFiatAmount('300,75'), 300.75);
    });

    test('leaves a whole amount unchanged (300 → 300)', () {
      expect(chargedFiatAmount('300'), 300);
    });

    test('treats an empty string as zero', () {
      expect(chargedFiatAmount(''), 0);
    });

    test('keeps half-franc and sub-franc amounts (0.5 → 0.5, 1.49 → 1.49)', () {
      expect(chargedFiatAmount('0.5'), 0.5);
      expect(chargedFiatAmount('1.49'), 1.49);
    });

    test('does not round leftover Rappen up to the next franc (9999.63 → 9999.63)', () {
      expect(chargedFiatAmount('9999.63'), 9999.63);
    });

    test('throws on structurally invalid input instead of guessing', () {
      expect(() => chargedFiatAmount('1.000,000'), throwsFormatException);
      expect(() => chargedFiatAmount('3,5,7'), throwsFormatException);
    });

    test('quotes thousands groups with a decimal of the other separator', () {
      expect(chargedFiatAmount('1.300,75'), 1300.75);
      expect(chargedFiatAmount('1,300.75'), 1300.75);
    });

    test('reads a thousands group as thousands, not as a 3-decimal fraction', () {
      // CHF/EUR have at most two decimal places, so `10,000` / `105.000`
      // cannot be a Rappen amount — they are ten thousand / one hundred five
      // thousand. Parsing them as 10.0 would quote 1/1000th of the buy.
      expect(chargedFiatAmount('1,000'), 1000);
      expect(chargedFiatAmount('10,000'), 10000);
      expect(chargedFiatAmount('1.000'), 1000);
      expect(chargedFiatAmount('90.000'), 90000);
      expect(chargedFiatAmount('105.000'), 105000);
      expect(chargedFiatAmount("105'000"), 105000);
    });
  });

  group('tryParseFiatAmount', () {
    test('accepts a comma decimal', () {
      expect(tryParseFiatAmount('300,75'), 300.75);
    });

    test('reads thousands groups plus a decimal of the other separator', () {
      expect(tryParseFiatAmount('1.300,75'), 1300.75);
      expect(tryParseFiatAmount('1,300.75'), 1300.75);
      expect(tryParseFiatAmount('1.000,5'), 1000.5);
      expect(tryParseFiatAmount('1,000.5'), 1000.5);
      expect(tryParseFiatAmount('1.000.000,50'), 1000000.5);
      expect(tryParseFiatAmount('1,000,000.50'), 1000000.5);
      expect(tryParseFiatAmount('105.000,05'), 105000.05);
    });

    test('rejects mixed input that is not thousands groups then a decimal', () {
      expect(tryParseFiatAmount('1.000.50'), isNull);
      expect(tryParseFiatAmount('1,000,50'), isNull);
      expect(tryParseFiatAmount('1,000.000'), isNull);
      expect(tryParseFiatAmount('1.00,50'), isNull);
      expect(tryParseFiatAmount('0.105,50'), isNull);
      expect(tryParseFiatAmount('1.000,505'), isNull);
    });

    test('reads a trailing separator as a decimal still being typed', () {
      expect(tryParseFiatAmount('1.'), 1);
      expect(tryParseFiatAmount('105,'), 105);
      expect(tryParseFiatAmount('1.000,'), 1000);
      expect(tryParseFiatAmount('1,000.'), 1000);
      expect(tryParseFiatAmount("1'000."), 1000);
    });

    test('rejects a trailing separator after a decimal part or alone', () {
      expect(tryParseFiatAmount('1.50.'), isNull);
      expect(tryParseFiatAmount('1,5,'), isNull);
      expect(tryParseFiatAmount('.'), isNull);
      expect(tryParseFiatAmount('1..'), isNull);
    });

    test('treats separator + 3 digits as a thousands group', () {
      expect(tryParseFiatAmount('1,000'), 1000);
      expect(tryParseFiatAmount('1.000'), 1000);
      expect(tryParseFiatAmount('105.000'), 105000);
      expect(tryParseFiatAmount('105,000'), 105000);
      expect(tryParseFiatAmount("90'000"), 90000);
    });

    test('still accepts unambiguous decimals', () {
      expect(tryParseFiatAmount('0,5'), 0.5);
      expect(tryParseFiatAmount('1,50'), 1.5);
    });

    test('plain six-digit amounts stay themselves', () {
      expect(tryParseFiatAmount('105000'), 105000);
    });

    test('optional leading minus is still parsed (sell cubit contract)', () {
      expect(tryParseFiatAmount('-100'), -100);
      expect(tryParseFiatAmount('-1.5'), -1.5);
      expect(tryParseFiatAmount('-1,50'), -1.5);
      expect(chargedFiatAmount('-100'), -100);
    });

    test('three fractional digits after a leading zero are not a thousands group', () {
      expect(tryParseFiatAmount('0.105'), isNull);
      expect(tryParseFiatAmount('0,001'), isNull);
      expect(tryParseFiatAmount('0.010'), isNull);
    });

    test('malformed apostrophe or mixed grouping is rejected, not stripped to digits', () {
      expect(tryParseFiatAmount("0'105"), isNull);
      expect(tryParseFiatAmount("1'23"), isNull);
      expect(tryParseFiatAmount('1.000,000'), isNull);
    });
  });

  group('grouped amounts across locales, paste and typing', () {
    // The filter of both amount fields: a paste reaches the parser as the
    // field holds it, without the characters the field refuses.
    final fieldFilter = FilteringTextInputFormatter.allow(RegExp("[0-9.,']"));
    String throughField(String pasted) => fieldFilter
        .formatEditUpdate(TextEditingValue.empty, TextEditingValue(text: pasted))
        .text;

    const locales = ['de_CH', 'de_DE', 'en_US', 'en_GB'];
    const values = [0.5, 1.0, 12.3, 999.99, 1000.0, 1000.5, 12345.67, 1000000.0, 1234567.89];

    tearDown(() => Intl.defaultLocale = null);

    for (final locale in locales) {
      test('$locale: 1.000 and 1,000 both read as one thousand, never as one', () {
        Intl.defaultLocale = locale;
        expect(tryParseFiatAmount('1.000'), 1000);
        expect(tryParseFiatAmount('1,000'), 1000);
        expect(tryParseFiatAmount("1'000"), 1000);
        expect(tryParseFiatAmount('1.000,50'), 1000.5);
        expect(tryParseFiatAmount('1,000.50'), 1000.5);
        expect(tryParseFiatAmount('1.5'), 1.5);
        expect(tryParseFiatAmount('1,5'), 1.5);
        expect(tryParseFiatAmount('1.000,000'), isNull);
        expect(tryParseFiatAmount('1.000.50'), isNull);
      });

      test('$locale: an amount the locale formats with two decimals pastes back unchanged', () {
        final format = NumberFormat('#,##0.00', locale);
        for (final value in values) {
          final shown = format.format(value);
          expect(tryParseFiatAmount(throughField(shown)), value, reason: '$locale shows "$shown"');
        }
      });

      test('$locale: a whole amount the locale formats with grouping pastes back unchanged', () {
        final format = NumberFormat('#,##0', locale);
        for (final value in [1, 999, 1000, 25000, 1000000]) {
          final shown = format.format(value);
          expect(tryParseFiatAmount(throughField(shown)), value, reason: '$locale shows "$shown"');
        }
      });
    }

    test("the app's own amount format pastes back unchanged", () {
      for (final value in values) {
        final shown = groupSwissDigits(value.toStringAsFixed(2));
        expect(tryParseFiatAmount(throughField(shown)), value, reason: 'app shows "$shown"');
      }
    });

    // Each step is what the parser reads after one more character. Typing
    // ends where a paste of the same text ends, and the thousand appears
    // only with the third digit of the group, as the field shows it.
    const typed = <String, List<double?>>{
      '1.000': [1, 1, 1, 1, 1000],
      '1,000': [1, 1, 1, 1, 1000],
      "1'000": [1, null, null, null, 1000],
      '1.000,50': [1, 1, 1, 1, 1000, 1000, 1000.5, 1000.5],
      '1,000.50': [1, 1, 1, 1, 1000, 1000, 1000.5, 1000.5],
      '1.000.000': [1, 1, 1, 1, 1000, 1000, null, null, 1000000],
      '300,75': [3, 30, 300, 300, 300.7, 300.75],
      '1.000,000': [1, 1, 1, 1, 1000, 1000, 1000, 1000, null],
    };
    for (final entry in typed.entries) {
      test('typing ${entry.key} one character at a time ends where a paste ends', () {
        final text = entry.key;
        final steps = [for (var i = 1; i <= text.length; i++) tryParseFiatAmount(text.substring(0, i))];
        expect(steps, entry.value);
        expect(steps.last, tryParseFiatAmount(text));
      });
    }
  });
}
