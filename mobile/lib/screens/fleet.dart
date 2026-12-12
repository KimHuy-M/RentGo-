import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../widgets.dart';
import 'search.dart';

Color listingColor(String listing, ColorScheme scheme) => switch (listing) {
      'published' => Colors.green.shade700,
      'pending' => Colors.orange.shade800,
      'returned' || 'rejected' || 'hidden' => scheme.error,
      _ => scheme.outline,
    };

/// Owner dashboard: own vehicles with listing and operational state.
class FleetScreen extends StatefulWidget {
  const FleetScreen({super.key});

  @override
  State<FleetScreen> createState() => _FleetScreenState();
}

class _FleetScreenState extends State<FleetScreen> {
  final _loader = GlobalKey<LoaderState<List>>();

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    _loader.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My fleet')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(const AddVehicleScreen()),
        icon: const Icon(Icons.add),
        label: const Text('Add vehicle'),
      ),
      body: Loader<List>(
        key: _loader,
        load: () async => (await api.get('vehicles') as List).where((v) => v['owner_id'] == api.myId).toList(),
        empty: 'No vehicles yet. Add one and an Administrator will review it.',
        builder: (context, items, _) => ListView.builder(
          padding: const EdgeInsets.only(bottom: 96),
          itemCount: items.length,
          itemBuilder: (context, i) {
            final v = items[i] as Map;
            final scheme = Theme.of(context).colorScheme;
            return Card(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: ListTile(
                leading: CircleAvatar(child: Icon(categoryIcon(v['category']))),
                title: Text(v['name'].toString()),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(spacing: 6, runSpacing: 4, children: [
                    Tag(capitalize(v['listing'].toString()), color: listingColor(v['listing'].toString(), scheme)),
                    if (v['operational'] != 'available') Tag(capitalize(v['operational'].toString()), color: scheme.error),
                    Tag('${usd(v['rate'])}/day'),
                    if (v['pending_percent'] != null) Tag('Fee change pending', color: Colors.orange.shade800),
                  ]),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(OwnerVehicleScreen(id: v['id'].toString())),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Weekly pickup/return windows applied to the selected open days.
class WeeklyHours {
  Set<int> days = {1, 2, 3, 4, 5, 6, 7};
  int pickupOpens = 7 * 60, pickupCloses = 19 * 60, returnOpens = 7 * 60, returnCloses = 20 * 60;

  List<Map<String, dynamic>> toApi() => [
        for (final d in days.toList()..sort()) ...[
          {'weekday': d, 'kind': 'pickup', 'opens': hhmm(pickupOpens), 'closes': hhmm(pickupCloses)},
          {'weekday': d, 'kind': 'return', 'opens': hhmm(returnOpens), 'closes': hhmm(returnCloses)},
        ],
      ];

  String? get problem {
    if (days.isEmpty) return 'Choose at least one open day';
    if (pickupOpens >= pickupCloses || returnOpens >= returnCloses) return 'Opening time must be before closing time';
    return null;
  }
}

class HoursEditor extends StatefulWidget {
  const HoursEditor({super.key, required this.hours});
  final WeeklyHours hours;

  @override
  State<HoursEditor> createState() => _HoursEditorState();
}

class _HoursEditorState extends State<HoursEditor> {
  Widget _time(int value, ValueChanged<int> onChanged) => DropdownButton<int>(
        value: value,
        items: [for (var m = 0; m <= 23 * 60 + 30; m += 30) DropdownMenuItem(value: m, child: Text(hhmm(m)))],
        onChanged: (v) => setState(() => onChanged(v!)),
      );

  @override
  Widget build(BuildContext context) {
    final h = widget.hours;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 6, children: [
        for (var d = 1; d <= 7; d++)
          FilterChip(
            label: Text(weekdays[d - 1]),
            selected: h.days.contains(d),
            onSelected: (on) => setState(() => on ? h.days.add(d) : h.days.remove(d)),
          ),
      ]),
      Row(children: [
        const SizedBox(width: 64, child: Text('Pickup')),
        _time(h.pickupOpens, (v) => h.pickupOpens = v),
        const Text('  to  '),
        _time(h.pickupCloses, (v) => h.pickupCloses = v),
      ]),
      Row(children: [
        const SizedBox(width: 64, child: Text('Return')),
        _time(h.returnOpens, (v) => h.returnOpens = v),
        const Text('  to  '),
        _time(h.returnCloses, (v) => h.returnCloses = v),
      ]),
      if (h.problem != null) Text(h.problem!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ]);
  }
}

class AddVehicleScreen extends StatefulWidget {
  const AddVehicleScreen({super.key});

  @override
  State<AddVehicleScreen> createState() => _AddVehicleScreenState();
}

class _AddVehicleScreenState extends State<AddVehicleScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _location = TextEditingController(text: 'Phnom Penh');
  final _registration = TextEditingController();
  final _description = TextEditingController();
  final _rate = TextEditingController();
  final _percent = TextEditingController(text: '0');
  final _hours = WeeklyHours();
  String _category = 'motorcycle';
  bool _busy = false;

  Future<void> _submit() async {
    if (!_form.currentState!.validate() || _hours.problem != null) return;
    setState(() => _busy = true);
    final ok = await attempt(context, () => api.post('vehicles', {
          'name': _name.text.trim(),
          'category': _category,
          'location': _location.text.trim(),
          if (_registration.text.trim().isNotEmpty) 'registration': _registration.text.trim(),
          if (_description.text.trim().isNotEmpty) 'description': _description.text.trim(),
          'rate': _rate.text.trim(),
          'percent': _percent.text.trim(),
          'hours': _hours.toApi(),
        }), done: 'Submitted for Administrator review');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final money = RegExp(r'^\d+(\.\d{1,2})?$');
    return Scaffold(
      appBar: AppBar(title: const Text('Add vehicle')),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          SegmentedButton<String>(
            segments: [
              for (final c in ['motorcycle', 'car', 'bicycle'])
                ButtonSegment(value: c, icon: Icon(categoryIcon(c)), label: Text(capitalize(c))),
            ],
            selected: {_category},
            onSelectionChanged: (s) => setState(() => _category = s.first),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Name, e.g. Honda Click 2023'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _location,
            decoration: const InputDecoration(labelText: 'Pickup location'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _registration,
            maxLength: 40,
            decoration: const InputDecoration(labelText: 'Registration (optional, where applicable)'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _description,
            maxLength: 2000,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Description (optional)'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _rate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Daily rate (USD per 24 hours)', prefixText: '\$ '),
            validator: (v) => money.hasMatch((v ?? '').trim()) && double.parse(v!.trim()) > 0 ? null : 'Enter a price, e.g. 12.50',
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _percent,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Cancellation fee (% of rental total)',
              suffixText: '%',
              helperText: '0 means free cancellation. An Administrator approves this policy.',
            ),
            validator: (v) => money.hasMatch((v ?? '').trim()) && double.parse(v!.trim()) <= 100 ? null : 'Enter 0 to 100',
          ),
          const SizedBox(height: 20),
          Text('Opening hours (Cambodia time)', style: Theme.of(context).textTheme.titleMedium),
          HoursEditor(hours: _hours),
          const SizedBox(height: 24),
          FilledButton(onPressed: _busy ? null : _submit, child: const Text('Submit for review')),
        ]),
      ),
    );
  }
}

/// Owner management of one vehicle: status, price, policy, hours, closures and Maintenance.
class OwnerVehicleScreen extends StatefulWidget {
  const OwnerVehicleScreen({super.key, required this.id});
  final String id;

  @override
  State<OwnerVehicleScreen> createState() => _OwnerVehicleScreenState();
}

class _OwnerVehicleScreenState extends State<OwnerVehicleScreen> {
  final _loader = GlobalKey<LoaderState<Map>>();
  String get _path => 'vehicles/${widget.id}';

  Future<void> _do(Future<void> Function() action, String done) async {
    if (await attempt(context, action, done: done)) _loader.currentState?.reload();
  }

  Future<void> _addPhoto() async {
    final source = await showDialog<ImageSource>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add vehicle photo'),
        content: const Text('Use a clear JPG or PNG photo. Catalogue photos are visible to signed-in RentGo users.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          OutlinedButton.icon(onPressed: () => Navigator.pop(context, ImageSource.gallery), icon: const Icon(Icons.photo_library), label: const Text('Gallery')),
          FilledButton.icon(onPressed: () => Navigator.pop(context, ImageSource.camera), icon: const Icon(Icons.photo_camera), label: const Text('Camera')),
        ],
      ),
    );
    if (source == null || !mounted) return;
    final XFile? picked = await ImagePicker().pickImage(source: source, imageQuality: 90, maxWidth: 2400);
    if (picked == null) return;
    final Uint8List bytes = await picked.readAsBytes();
    if (!mounted) return;
    if (bytes.length > 10 * 1024 * 1024) {
      toast(context, 'Photo is larger than 10 MB', error: true);
      return;
    }
    final name = picked.name.toLowerCase().endsWith('.png') ? picked.name : '${picked.name.split('.').first}.jpg';
    await _do(() async => api.uploadVehiclePhoto(widget.id, bytes: bytes, filename: name), 'Vehicle photo uploaded');
  }

  Future<void> _editRequirements(List<Map> existing) async {
    String join(bool required) => existing
        .where((item) => item['required'] == required)
        .map((item) => item['kind'].toString())
        .join('\n');
    final values = await askFields(context, title: 'Extra document requirements', intro: 'NID or Passport is always required. Cars also require a driving license.', fields: [
      FieldSpec('required', 'Required documents', initial: join(true), required: false, lines: 3, helper: 'One per line or separated by commas'),
      FieldSpec('optional', 'Optional documents', initial: join(false), required: false, lines: 3, helper: 'One per line or separated by commas'),
    ]);
    if (values == null || !mounted) return;
    List<String> names(String value) => value
        .split(RegExp(r'[\n,]'))
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .toList();
    final required = names(values['required'] ?? '');
    final optional = names(values['optional'] ?? '');
    if (required.any((name) => name.length > 64) || optional.any((name) => name.length > 64)) {
      toast(context, 'Document names must be 64 characters or fewer', error: true);
      return;
    }
    final seen = <String>{};
    final documents = <Map<String, dynamic>>[];
    for (final item in [...required.map((name) => (name, true)), ...optional.map((name) => (name, false))]) {
      if (seen.add(item.$1.toLowerCase())) documents.add({'kind': item.$1, 'required': item.$2});
    }
    await _do(() => api.put('$_path/requirements', {'documents': documents}), 'Document requirements saved');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Vehicle')),
      body: Loader<Map>(
        key: _loader,
        load: () async => Map<String, dynamic>.from(await api.get(_path)),
        isEmpty: (_) => false,
        builder: (context, v, _) {
          final scheme = Theme.of(context).colorScheme;
          final listing = v['listing'].toString();
          final log = (v['reviews_log'] as List? ?? []).cast<Map>();
          final fees = (v['fee_history'] as List? ?? []).cast<Map>();
          final pendingFee = fees.where((f) => f['state'] == 'pending').firstOrNull;
          final closures = (v['closures'] as List).cast<Map>();
          final photos = (v['photos'] as List? ?? []).cast<Map>();
          final requirements = (v['requirements'] as List? ?? []).cast<Map>();
          return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
            ListTile(
              leading: CircleAvatar(child: Icon(categoryIcon(v['category']))),
              title: Text(v['name'].toString(), style: Theme.of(context).textTheme.titleLarge),
              subtitle: Wrap(spacing: 6, children: [Tag(capitalize(listing), color: listingColor(listing, scheme))]),
            ),
            if (log.isNotEmpty && log.last['reason'] != null && listing != 'published')
              Card(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                color: scheme.errorContainer,
                child: Padding(padding: const EdgeInsets.all(12), child: Text('Administrator: ${log.last['reason']}')),
              ),
            if (listing == 'returned' || listing == 'draft')
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: FilledButton.icon(
                  icon: const Icon(Icons.send),
                  label: const Text('Resubmit for review'),
                  onPressed: () async {
                    final values = await askFields(context, title: 'Resubmit', fields: [
                      FieldSpec('percent', 'Cancellation fee %', number: true, initial: v['fee_policy']?['percent']?.toString() ?? '0'),
                    ]);
                    if (values != null) await _do(() => api.post('$_path/submit', {'percent': values['percent']}), 'Resubmitted');
                  },
                ),
              ),
            Section(
              title: 'Vehicle photos',
              trailing: TextButton.icon(onPressed: _addPhoto, icon: const Icon(Icons.add_a_photo), label: const Text('Add')),
              children: [
                if (photos.isEmpty) const Text('No catalogue photos yet.'),
                if (photos.isNotEmpty)
                  SizedBox(
                    height: 150,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: photos.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, index) {
                        final photo = photos[index];
                        return Stack(children: [
                          VehiclePhoto(vehicle: widget.id, photo: photo['id'] as int, width: 184, height: 144),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: IconButton.filledTonal(
                              tooltip: 'Remove photo',
                              onPressed: () => _do(() => api.delete('$_path/photos/${photo['id']}'), 'Vehicle photo removed'),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ),
                        ]);
                      },
                    ),
                  ),
              ],
            ),
            Section(title: 'Availability', children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Under maintenance'),
                subtitle: const Text('Blocks new bookings. Existing bookings stay and must be fulfilled or replaced.'),
                value: v['operational'] == 'maintenance',
                onChanged: (on) => _do(() => api.put('$_path/availability', {'state': on ? 'maintenance' : 'available'}),
                    on ? 'Marked under maintenance' : 'Available again'),
              ),
            ]),
            Section(
              title: 'Price and details',
              trailing: IconButton(
                tooltip: 'Edit',
                icon: const Icon(Icons.edit),
                onPressed: () async {
                  final values = await askFields(context, title: 'Edit vehicle', fields: [
                    FieldSpec('name', 'Name', initial: v['name'].toString()),
                    FieldSpec('location', 'Location', initial: v['location'].toString()),
                    FieldSpec('registration', 'Registration', required: false, initial: v['registration']?.toString() ?? ''),
                    FieldSpec('rate', 'Daily rate (USD)', number: true, initial: v['rate'].toString(),
                        helper: 'Applies to new bookings only'),
                    FieldSpec('description', 'Description', required: false, lines: 3, initial: v['description']?.toString() ?? ''),
                  ]);
                  if (values != null) await _do(() => api.patch(_path, values), 'Saved');
                },
              ),
              children: [
                InfoRow('Daily rate', usd(v['rate'])),
                InfoRow('Location', v['location'].toString()),
                if ((v['registration'] ?? '').toString().isNotEmpty) InfoRow('Registration', v['registration'].toString()),
                if ((v['description'] ?? '').toString().isNotEmpty) InfoRow('Description', v['description'].toString()),
              ],
            ),
            Section(
              title: 'Cancellation policy',
              trailing: pendingFee == null && listing == 'published'
                  ? TextButton(
                      onPressed: () async {
                        final values = await askFields(context, title: 'Propose new fee',
                            intro: 'An Administrator must approve it. Existing bookings keep their current fee.',
                            fields: [const FieldSpec('percent', 'Cancellation fee %', number: true)]);
                        if (values != null) await _do(() => api.post('$_path/fee-policy', {'percent': values['percent']}), 'Sent for approval');
                      },
                      child: const Text('Change'))
                  : null,
              children: [
                InfoRow('Approved', v['fee_policy'] == null ? 'None yet' : pct(v['fee_policy']['percent'])),
                if (pendingFee != null) InfoRow('Waiting for approval', pct(pendingFee['percent']), color: Colors.orange.shade800),
                for (final f in fees.where((f) => f['state'] == 'rejected'))
                  InfoRow('Rejected ${pct(f['percent'])}', f['reason']?.toString() ?? ''),
              ],
            ),
            Section(
              title: 'Extra document requirements',
              trailing: IconButton(tooltip: 'Edit requirements', icon: const Icon(Icons.edit), onPressed: () => _editRequirements(requirements)),
              children: [
                const Text('Platform requirements: NID or Passport, plus a driving license for cars.'),
                const SizedBox(height: 6),
                if (requirements.isEmpty) const Text('No extra documents required.'),
                for (final r in requirements) InfoRow(r['kind'].toString(), r['required'] == true ? 'Required' : 'Optional'),
              ],
            ),
            Section(
              title: 'Opening hours',
              trailing: IconButton(
                tooltip: 'Edit hours',
                icon: const Icon(Icons.edit),
                onPressed: () async {
                  final hours = WeeklyHours();
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Opening hours'),
                      content: SingleChildScrollView(child: HoursEditor(hours: hours)),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
                      ],
                    ),
                  );
                  if (ok == true && hours.problem == null) {
                    await _do(() => api.put('$_path/hours', {'hours': hours.toApi()}), 'Hours saved. Existing bookings are unchanged.');
                  }
                },
              ),
              children: [
                for (final kind in ['pickup', 'return'])
                  InfoRow(capitalize(kind), describeHours((v['hours'] as List).cast<Map>().where((h) => h['kind'] == kind).toList())),
              ],
            ),
            Section(
              title: 'Temporary closures',
              trailing: IconButton(
                tooltip: 'Add closure',
                icon: const Icon(Icons.add),
                onPressed: () async {
                  final kind = await showDialog<String>(
                    context: context,
                    builder: (context) => SimpleDialog(
                      title: const Text('What is closed?'),
                      children: [
                        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'both'), child: const Text('Pickup and return')),
                        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'pickup'), child: const Text('Pickup only')),
                        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'return'), child: const Text('Return only')),
                      ],
                    ),
                  );
                  if (kind == null || !context.mounted) return;
                  final now = DateTime.now();
                  final range = await showDateRangePicker(context: context, firstDate: now, lastDate: now.add(const Duration(days: 365)));
                  if (range == null || !context.mounted) return;
                  final values = await askFields(context, title: 'Closure reason', fields: [const FieldSpec('reason', 'Reason', required: false)]);
                  if (values == null) return;
                  final f = DateFormat('yyyy-MM-dd');
                  await _do(() => api.post('$_path/closures', {'start': f.format(range.start), 'end': f.format(range.end), 'kind': kind, 'reason': values['reason']}),
                      'Closure added');
                },
              ),
              children: [
                if (closures.isEmpty) const Text('No closures'),
                for (final k in closures)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${k['start']} → ${k['end']} · ${capitalize(k['kind']?.toString() ?? 'both')}'),
                    subtitle: Text((k['reason'] ?? '').toString()),
                    trailing: IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _do(() => api.delete('$_path/closures/${k['id']}'), 'Closure removed'),
                    ),
                  ),
              ],
            ),
          ]);
        },
      ),
    );
  }
}
