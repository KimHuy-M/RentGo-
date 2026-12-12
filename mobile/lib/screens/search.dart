import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../widgets.dart';
import 'bookings.dart';

/// A pickup/return choice in Cambodia time: a calendar day plus minutes after midnight (:00/:30 only).
class Moment {
  const Moment(this.day, this.minutes);
  final DateTime day;
  final int minutes;
  DateTime get utc => fromCambodia(day, minutes);
  String get label => '${DateFormat('EEE d MMM').format(day)}, ${hhmm(minutes)}';
}

Moment defaultPickup() {
  final now = DateTime.now().toUtc().add(cambodiaOffset);
  final tomorrow = DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
  return Moment(tomorrow, 9 * 60);
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  String? _category;
  final _location = TextEditingController();
  Moment _pickup = defaultPickup();
  late Moment _return = Moment(_pickup.day.add(const Duration(days: 1)), _pickup.minutes);
  Future<List>? _results;

  String? get _problem {
    final a = _pickup.utc, z = _return.utc, now = DateTime.now().toUtc();
    if (a.difference(now) < const Duration(hours: 1)) return 'Pickup must be at least 1 hour from now.';
    if (a.difference(now) > const Duration(days: 30)) return 'Pickup must be within 30 days.';
    if (z.difference(a) < const Duration(hours: 24)) return 'Rentals last at least 24 hours.';
    if (z.difference(a) > const Duration(days: 30)) return 'Rentals last at most 30 days.';
    return null;
  }

  void _search() {
    if (_problem != null) return;
    final location = _location.text.trim();
    setState(() {
      _results = api.get('vehicles/search', {
        'pickup': _pickup.utc.toIso8601String(),
        'dropoff': _return.utc.toIso8601String(),
        'category': ?_category,
        if (location.isNotEmpty) 'location': location,
      }).then((v) => v as List);
    });
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    return Scaffold(
      appBar: AppBar(title: const Text('Find a vehicle')),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Wrap(spacing: 8, children: [
            for (final c in [null, 'motorcycle', 'car', 'bicycle'])
              ChoiceChip(
                avatar: c == null ? null : Icon(categoryIcon(c), size: 18),
                label: Text(c == null ? 'All' : capitalize(c)),
                selected: _category == c,
                onSelected: (_) => setState(() => _category = c),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: TextField(
            controller: _location,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Location (optional)', prefixIcon: Icon(Icons.location_on_outlined)),
          ),
        ),
        MomentPicker(label: 'Pickup', value: _pickup, onChanged: (m) => setState(() => _pickup = m)),
        MomentPicker(label: 'Return', value: _return, onChanged: (m) => setState(() => _return = m)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (problem != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(problem, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            FilledButton.icon(onPressed: problem == null ? _search : null, icon: const Icon(Icons.search), label: const Text('Search available vehicles')),
            const SizedBox(height: 4),
            const Text('Times are Cambodia time. Choose :00 or :30.', textAlign: TextAlign.center),
          ]),
        ),
        if (_results != null)
          FutureBuilder<List>(
            future: _results,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
              }
              if (snap.hasError) return Message(icon: Icons.cloud_off, text: snap.error.toString(), action: 'Try again', onAction: _search);
              final items = snap.data!;
              if (items.isEmpty) {
                return const Message(icon: Icons.event_busy, text: 'No vehicles are free for these times. Try other dates or a different type.');
              }
              return Column(children: [
                for (final v in items)
                  Card(
                    margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: ListTile(
                      contentPadding: const EdgeInsets.all(12),
                      leading: CircleAvatar(child: Icon(categoryIcon(v['category']))),
                      title: Text(v['name'].toString()),
                      subtitle: Text('${v['location']} · ${usd(v['rate'])}/day'
                          '${v['rating'] != null ? ' · ★ ${v['rating']}' : ''}'),
                      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(usd(v['total']), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                        Text('${v['days']} day${v['days'] == 1 ? '' : 's'}'),
                      ]),
                      onTap: () => Navigator.push(context, MaterialPageRoute(
                          builder: (_) => VehicleScreen(id: v['id'].toString(), pickup: _pickup, dropoff: _return))),
                    ),
                  ),
              ]);
            },
          ),
      ]),
    );
  }
}

class MomentPicker extends StatelessWidget {
  const MomentPicker({super.key, required this.label, required this.value, required this.onChanged});
  final String label;
  final Moment value;
  final ValueChanged<Moment> onChanged;

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now().toUtc().add(cambodiaOffset);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Row(children: [
        SizedBox(width: 64, child: Text(label, style: Theme.of(context).textTheme.titleSmall)),
        Expanded(
          child: OutlinedButton.icon(
            icon: const Icon(Icons.calendar_today, size: 18),
            label: Text(DateFormat('EEE d MMM yyyy').format(value.day)),
            onPressed: () async {
              final day = await showDatePicker(
                context: context,
                initialDate: value.day,
                firstDate: DateTime(today.year, today.month, today.day),
                lastDate: today.add(const Duration(days: 61)),
              );
              if (day != null) onChanged(Moment(day, value.minutes));
            },
          ),
        ),
        const SizedBox(width: 8),
        DropdownButton<int>(
          value: value.minutes,
          items: [for (var m = 0; m < 24 * 60; m += 30) DropdownMenuItem(value: m, child: Text(hhmm(m)))],
          onChanged: (m) => onChanged(Moment(value.day, m!)),
        ),
      ]),
    );
  }
}

/// Vehicle details plus the booking summary and Confirm Cash Booking action.
class VehicleScreen extends StatefulWidget {
  const VehicleScreen({super.key, required this.id, this.pickup, this.dropoff});
  final String id;
  final Moment? pickup;
  final Moment? dropoff;

  @override
  State<VehicleScreen> createState() => _VehicleScreenState();
}

class _VehicleScreenState extends State<VehicleScreen> {
  bool _busy = false;

  Future<Map> _load() async {
    final results = await Future.wait([api.get('vehicles/${widget.id}'), api.get('vehicles/${widget.id}/reviews')]);
    return {...results[0] as Map, 'reviews': results[1]};
  }

  Future<void> _book(Map v, String total) async {
    final ok = await confirmDialog(
      context,
      'Confirm Cash booking',
      'You will pay ${usd(total)} in Cash to the Owner at pickup. '
          'Bring your original ${v['category'] == 'car' ? 'National ID or Passport and Driving License' : 'National ID or Passport'}.',
      confirm: 'Confirm booking',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    String? id;
    await attempt(context, () async {
      final out = await api.post('bookings', {
        'vehicle': widget.id,
        'pickup': widget.pickup!.utc.toIso8601String(),
        'dropoff': widget.dropoff!.utc.toIso8601String(),
      });
      id = out['id'].toString();
    }, done: 'Booking confirmed');
    if (!mounted) return;
    setState(() => _busy = false);
    if (id != null) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => BookingScreen(id: id!, justBooked: true)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Vehicle')),
      body: Loader<Map>(
        load: _load,
        isEmpty: (_) => false,
        builder: (context, v, _) {
          final hours = (v['hours'] as List).cast<Map>();
          final requirements = (v['requirements'] as List).cast<Map>();
          final reviews = (v['reviews'] as List).cast<Map>();
          final percent = v['fee_policy']?['percent'];
          String? total;
          int? days;
          if (widget.pickup != null) {
            final seconds = widget.dropoff!.utc.difference(widget.pickup!.utc).inSeconds;
            days = (seconds + 86399) ~/ 86400;
            total = multiply(v['rate'], days);
          }
          return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            if ((v['photos'] as List? ?? []).isNotEmpty)
              SizedBox(
                height: 168,
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  scrollDirection: Axis.horizontal,
                  itemCount: (v['photos'] as List).length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final photo = (v['photos'] as List)[index] as Map;
                    return VehiclePhoto(vehicle: widget.id, photo: photo['id'] as int, width: 224, height: 160);
                  },
                ),
              ),
            ListTile(
              leading: CircleAvatar(radius: 28, child: Icon(categoryIcon(v['category']), size: 30)),
              title: Text(v['name'].toString(), style: Theme.of(context).textTheme.titleLarge),
              subtitle: Text('${capitalize(v['category'].toString())} · ${v['location']}'),
            ),
            if (v['description'] != null && v['description'].toString().isNotEmpty)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(v['description'].toString())),
            Section(title: 'Price and terms', children: [
              InfoRow('Daily rate', '${usd(v['rate'])} / 24 hours', strong: true),
              InfoRow('Cancellation fee', percent == null ? 'Not approved' : (isZero(percent) ? 'Free (\$0)' : '${pct(percent)} of the rental total')),
              const InfoRow('Payment', 'Cash at pickup'),
              InfoRow('Documents', [
                'NID or Passport',
                if (v['category'] == 'car') 'Driving License',
                for (final r in requirements) '${r['kind']}${r['required'] == true ? '' : ' (optional)'}',
              ].join(', ')),
            ]),
            Section(title: 'Pickup and return hours', children: [
              for (final kind in ['pickup', 'return'])
                InfoRow(capitalize(kind), describeHours(hours.where((h) => h['kind'] == kind).toList())),
            ]),
            if (total != null)
              Section(title: 'Booking summary', children: [
                InfoRow('Pickup', widget.pickup!.label),
                InfoRow('Return', widget.dropoff!.label),
                InfoRow('Charged days', '$days'),
                InfoRow('Total (Cash at pickup)', usd(total), strong: true),
                const SizedBox(height: 8),
                Text('The price and cancellation percentage are fixed when you confirm. '
                    'Upload your documents from the booking after confirming.',
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _busy || api.myId == v['owner_id'] ? null : () => _book(v, total!),
                    child: Text(_busy ? 'Booking…' : 'Confirm Cash booking'),
                  ),
                ),
              ]),
            Section(title: 'Reviews', children: [
              if (reviews.isEmpty) const Text('No reviews yet'),
              for (final r in reviews)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Text('★ ${r['stars']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  title: Text((r['body'] ?? '').toString().isEmpty ? 'No comment' : r['body'].toString()),
                  subtitle: Text(dateTime(r['created_at'])),
                ),
            ]),
          ]);
        },
      ),
    );
  }
}

/// Exact decimal multiplication of a USD string by whole days.
String multiply(dynamic rate, int days) {
  final parts = rate.toString().split('.');
  final cents = int.parse(parts[0]) * 100 + int.parse((parts.length > 1 ? parts[1] : '0').padRight(2, '0').substring(0, 2));
  final total = cents * days;
  return '${total ~/ 100}.${(total % 100).toString().padLeft(2, '0')}';
}

String describeHours(List<Map> rows) {
  if (rows.isEmpty) return 'Closed';
  final byDay = <int, List<String>>{};
  for (final r in rows) {
    byDay.putIfAbsent(r['weekday'] as int, () => []).add('${r['opens'].toString().substring(0, 5)}–${r['closes'].toString().substring(0, 5)}');
  }
  final groups = <String, List<String>>{};
  for (var d = 1; d <= 7; d++) {
    groups.putIfAbsent(byDay[d]?.join(', ') ?? 'Closed', () => []).add(weekdays[d - 1]);
  }
  return groups.entries.map((e) => '${e.value.length == 7 ? 'Every day' : e.value.join(' ')}: ${e.key}').join('\n');
}
