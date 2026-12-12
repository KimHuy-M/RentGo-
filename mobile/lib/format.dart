import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Cambodia uses UTC+7 all year (no daylight saving).
const cambodiaOffset = Duration(hours: 7);

/// Converts an API timestamp to Cambodia wall-clock time.
DateTime toLocal(dynamic iso) =>
    DateTime.parse(iso as String).toUtc().add(cambodiaOffset);

/// Converts a Cambodia wall-clock date and time to a UTC instant for the API.
DateTime fromCambodia(DateTime day, int minutes) => DateTime.utc(
  day.year,
  day.month,
  day.day,
).add(Duration(minutes: minutes)).subtract(cambodiaOffset);

String dateTime(dynamic iso) => iso == null
    ? '—'
    : DateFormat('EEE d MMM yyyy, HH:mm').format(toLocal(iso));
String shortDate(dynamic iso) =>
    iso == null ? '—' : DateFormat('d MMM, HH:mm').format(toLocal(iso));
String hhmm(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

/// Money values arrive as decimal strings or numbers; never use floating point for totals.
String usd(dynamic value) {
  if (value == null) return '—';
  final text = value.toString();
  final negative = text.startsWith('-');
  final digits = negative ? text.substring(1) : text;
  final parts = digits.split('.');
  final cents = (parts.length > 1 ? parts[1] : '')
      .padRight(2, '0')
      .substring(0, 2);
  return '${negative ? '-' : ''}\$${parts[0]}.$cents';
}

/// A percentage from the API ("10.00", "12.50") without trailing zeros: "10%", "12.5%".
String pct(dynamic value) {
  if (value == null) return '—';
  var text = value.toString();
  if (text.contains('.')) text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  return '$text%';
}

bool isNegative(dynamic value) =>
    value != null && value.toString().startsWith('-');
bool isZero(dynamic value) =>
    value == null || RegExp(r'^-?0*(\.0*)?$').hasMatch(value.toString());

const statusLabels = {
  'ST-01': 'Cash Reservation Approved',
  'ST-02': 'Pending Cancellation',
  'ST-03': 'Active',
  'ST-04': 'Completed',
  'ST-05': 'Cancelled',
  'ST-06': 'No-show',
};

Color statusColor(String status, ColorScheme scheme) => switch (status) {
  'ST-01' => scheme.primary,
  'ST-02' => Colors.orange.shade800,
  'ST-03' => Colors.green.shade700,
  'ST-04' => scheme.outline,
  _ => scheme.error,
};

IconData categoryIcon(String? category) => switch (category) {
  'car' => Icons.directions_car,
  'motorcycle' => Icons.two_wheeler,
  _ => Icons.pedal_bike,
};

String capitalize(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
