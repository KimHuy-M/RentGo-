import 'package:flutter_test/flutter_test.dart';
import 'package:rentgo/format.dart' hide isZero, isNegative;
import 'package:rentgo/format.dart' as f;
import 'package:rentgo/screens/auth.dart';
import 'package:rentgo/screens/search.dart';

void main() {
  test('USD values are formatted from decimal strings without floating point', () {
    expect(usd('51.00'), '\$51.00');
    expect(usd('25.5'), '\$25.50');
    expect(usd(12), '\$12.00');
    expect(usd('-15.00'), '-\$15.00');
    expect(usd(null), '—');
  });

  test('AT-09: 2 charged days at \$25.50 cost \$51.00', () {
    expect(multiply('25.50', 2), '51.00');
    expect(multiply('0.10', 3), '0.30');
    expect(multiply('12', 1), '12.00');
  });

  test('percentages from the API drop trailing zeros', () {
    expect(pct('10.00'), '10%');
    expect(pct('12.50'), '12.5%');
    expect(pct('0.00'), '0%');
    expect(pct(100), '100%');
    expect(pct(null), '—');
  });

  test('zero and negative balances', () {
    expect(f.isZero('0.00'), isTrue);
    expect(f.isZero('-0.00'), isTrue);
    expect(f.isZero('0.01'), isFalse);
    expect(f.isNegative('-20.00'), isTrue);
  });

  test('Cambodia wall-clock time converts to UTC and back (UTC+7)', () {
    final utc = fromCambodia(DateTime(2026, 12, 6), 9 * 60);
    expect(utc, DateTime.utc(2026, 12, 6, 2));
    expect(toLocal('2026-12-06T02:00:00Z').hour, 9);
    expect(toLocal('2026-12-06T02:00:00+00:00').hour, 9);
  });

  test('Cambodian phone numbers are normalised to international form', () {
    expect(normalizePhone('012 345 678'), '+85512345678');
    expect(normalizePhone('85512345678'), '+85512345678');
    expect(normalizePhone('+85512345678'), '+85512345678');
  });

  test('opening hours are summarised by day', () {
    final rows = [
      for (var d = 1; d <= 7; d++) {'weekday': d, 'kind': 'pickup', 'opens': '07:00:00', 'closes': '19:00:00'},
    ];
    expect(describeHours(rows), 'Every day: 07:00–19:00');
    expect(describeHours([rows.first]), 'Mon: 07:00–19:00\nTue Wed Thu Fri Sat Sun: Closed');
  });
}
