import 'package:file_picker/file_picker.dart';

import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../widgets.dart';
import 'search.dart';

/// My Rentals: bookings where I am the Customer or the Owner (Admins see all).
class BookingsScreen extends StatefulWidget {
  const BookingsScreen({super.key});

  @override
  State<BookingsScreen> createState() => _BookingsScreenState();
}

class _BookingsScreenState extends State<BookingsScreen> {
  final _loader = GlobalKey<LoaderState<List>>();
  String _filter = 'open';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rentals')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'open', label: Text('Current')),
                ButtonSegment(value: 'done', label: Text('Past')),
              ],
              selected: {_filter},
              onSelectionChanged: (s) => setState(() => _filter = s.first),
            ),
          ),
          Expanded(
            child: Loader<List>(
              key: _loader,
              load: () async => await api.get('bookings') as List,
              empty: 'No rentals yet. Find a vehicle in Explore.',
              builder: (context, all, _) {
                final open = ['ST-01', 'ST-02', 'ST-03'];
                final items = all
                    .where(
                      (b) => open.contains(b['status']) == (_filter == 'open'),
                    )
                    .toList();
                if (items.isEmpty) {
                  return ListView(
                    children: [
                      Message(
                        icon: Icons.inbox_outlined,
                        text: _filter == 'open'
                            ? 'No current rentals'
                            : 'No past rentals',
                      ),
                    ],
                  );
                }
                return ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final b = items[i] as Map;
                    final role = b['customer'] == api.myId
                        ? 'You rent'
                        : (b['owner_id'] == api.myId
                              ? 'You own'
                              : 'Admin view');
                    return Card(
                      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                      child: ListTile(
                        leading: CircleAvatar(
                          child: Icon(categoryIcon(b['category'])),
                        ),
                        title: Text(b['vehicle_name']?.toString() ?? 'Vehicle'),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${shortDate(b['pickup'])} → ${shortDate(b['dropoff'])} · $role',
                            ),
                            const SizedBox(height: 4),
                            StatusChip(b['status'].toString()),
                          ],
                        ),
                        trailing: Text(
                          usd(b['total']),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  BookingScreen(id: b['id'].toString()),
                            ),
                          );
                          _loader.currentState?.reload();
                        },
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Booking details with the actions each role may take in the current status.
class BookingScreen extends StatefulWidget {
  const BookingScreen({super.key, required this.id, this.justBooked = false});
  final String id;
  final bool justBooked;

  @override
  State<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends State<BookingScreen> {
  final _loader = GlobalKey<LoaderState<Map>>();
  String get _path => 'bookings/${widget.id}';

  Future<Map> _load() async {
    final b = Map<String, dynamic>.from(await api.get(_path));
    final extra = await Future.wait([
      api.get('$_path/cash').catchError((_) => []),
      api.get('$_path/timeline').catchError((_) => []),
      api.get('$_path/documents').catchError((_) => []),
    ]);
    return {
      ...b,
      'ledger': extra[0],
      'timeline': extra[1],
      'documents': extra[2],
    };
  }

  Future<void> _do(Future<void> Function() action, String done) async {
    if (await attempt(context, action, done: done)) {
      _loader.currentState?.reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Booking')),
      body: Loader<Map>(
        key: _loader,
        load: _load,
        isEmpty: (_) => false,
        builder: (context, b, _) {
          final customer = b['customer'] == api.myId;
          final owner = b['owner_id'] == api.myId;
          final status = b['status'].toString();
          final netDue = b['net_due'];
          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              if (widget.justBooked)
                Card(
                  margin: const EdgeInsets.all(16),
                  color: Theme.of(context).colorScheme.primaryContainer,
                  child: const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Your reservation is confirmed. Upload your identity documents below and bring the '
                      'originals and the Cash total to pickup.',
                    ),
                  ),
                ),
              ListTile(
                leading: CircleAvatar(child: Icon(categoryIcon(b['category']))),
                title: Text(
                  b['vehicle_name'].toString(),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: StatusChip(status),
                  ),
                ),
              ),
              Section(
                title: 'Rental',
                children: [
                  InfoRow('Reference', widget.id.substring(0, 8).toUpperCase()),
                  InfoRow('Pickup', dateTime(b['pickup'])),
                  if (status == 'ST-01' || status == 'ST-02')
                    InfoRow(
                      'Pickup deadline',
                      '${dateTime(b['pickup_deadline'])} (${b['grace_minutes']} min grace)',
                    ),
                  InfoRow('Return', dateTime(b['dropoff'])),
                  InfoRow('Location', b['location'].toString()),
                  if (status == 'ST-01')
                    InfoRow(
                      'Pickup reconfirmed',
                      b['reconfirmed'] == true ? 'Yes' : 'Not yet',
                    ),
                ],
              ),
              Section(
                title: 'Cash',
                children: [
                  InfoRow('Charged days', '${b['days']} × ${usd(b['rate'])}'),
                  InfoRow('Rental total', usd(b['total']), strong: true),
                  if (netDue != null && !isZero(netDue))
                    InfoRow(
                      isNegative(netDue)
                          ? 'Owner owes Customer'
                          : 'Customer owes Owner',
                      usd(netDue.toString().replaceFirst('-', '')),
                      strong: true,
                      color: isNegative(netDue) ? Colors.orange.shade800 : null,
                    ),
                  if (netDue != null &&
                      isZero(netDue) &&
                      (b['ledger'] as List).isNotEmpty)
                    const InfoRow('Payment', 'Fully paid'),
                  InfoRow(
                    'Cancellation fee',
                    isZero(b['fee_percent'])
                        ? 'Free'
                        : '${pct(b['fee_percent'])} of total',
                  ),
                  if (b['cancellation'] != null)
                    InfoRow(
                      'Cancellation',
                      '${capitalize(b['cancellation']['state'].toString())} · fee ${usd(b['cancellation']['fee'])}',
                    ),
                  for (final l in (b['ledger'] as List))
                    InfoRow(
                      '${l['reverses'] != null ? 'Correction: ' : ''}${ledgerLabel(l['kind'])}',
                      '${usd(l['amount'])} · ${shortDate(l['at_time'])}',
                    ),
                ],
              ),
              Section(
                title: customer ? 'Owner contact' : 'Customer contact',
                children: [
                  ..._contact(context, customer ? 'owner' : 'customer', b),
                ],
              ),
              if ((b['handovers'] as List).isNotEmpty)
                Section(
                  title: 'Pickup and return',
                  children: [
                    for (final h in b['handovers'] as List)
                      InfoRow(
                        capitalize(h['kind'].toString()),
                        '${dateTime(h['actual_at'])}\nOriginal ${h['original_kind']} ${h['kind'] == 'pickup' ? 'received' : 'returned to Customer'}\n${h['condition_notes']}',
                      ),
                  ],
                ),
              _documents(context, b, customer, owner, status),
              _actions(context, b, customer, owner, status),
              if (b['review'] != null)
                Section(
                  title: 'Review',
                  children: [
                    Text(
                      '★ ${b['review']['stars']}  ${b['review']['body'] ?? ''}',
                    ),
                    if (b['review']['hidden'] == true)
                      const Text('Hidden by an Administrator'),
                  ],
                ),
              ExpansionTile(
                title: const Text('History'),
                children: [
                  for (final e in (b['timeline'] as List).reversed)
                    ListTile(
                      dense: true,
                      title: Text(e['kind'].toString()),
                      subtitle: Text(
                        [
                          dateTime(e['at_time']),
                          if (e['request_detail'] != null) e['request_detail'],
                        ].join(' - '),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _contact(BuildContext context, String who, Map b) {
    final telegram = b['${who}_telegram'] == true
        ? b['${who}_phone']
        : b['${who}_telegram_phone'];
    return [
      InfoRow('Name', b['${who}_name'].toString()),
      InfoRow('Phone', b['${who}_phone'].toString()),
      InfoRow('Telegram', telegram?.toString() ?? 'Not available'),
      const SizedBox(height: 4),
      Text(
        'Agree changes, late returns and damage by phone or Telegram. Record the agreement in RentGo.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ];
  }

  Widget _documents(
    BuildContext context,
    Map b,
    bool customer,
    bool owner,
    String status,
  ) {
    final docs = (b['documents'] as List).cast<Map>();
    final canUpload =
        (customer || owner) && (status == 'ST-01' || status == 'ST-03');
    final needed = ['NID or passport', if (b['category'] == 'car') 'license'];
    return Section(
      title: 'Documents (private)',
      trailing: canUpload
          ? TextButton.icon(
              onPressed: () async {
                if (await uploadDocument(
                  context,
                  widget.id,
                  ownerCorrection: owner,
                )) {
                  _loader.currentState?.reload();
                }
              },
              icon: const Icon(Icons.upload_file),
              label: const Text('Add'),
            )
          : null,
      children: [
        if (docs.isEmpty)
          Text(
            customer
                ? 'Required: ${needed.join(', ')}.'
                : 'No documents uploaded yet.',
          ),
        for (final d in docs)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              d['mime'] == 'application/pdf'
                  ? Icons.picture_as_pdf
                  : Icons.image,
            ),
            title: Text(d['kind'].toString()),
            subtitle: Text(dateTime(d['created_at'])),
            trailing: IconButton(
              tooltip: 'View',
              icon: const Icon(Icons.visibility),
              onPressed: () => showDocument(context, widget.id, d),
            ),
          ),
      ],
    );
  }

  Widget _actions(
    BuildContext context,
    Map b,
    bool customer,
    bool owner,
    String status,
  ) {
    final buttons = <Widget>[];
    void add(
      String label,
      IconData icon,
      VoidCallback onPressed, {
      bool primary = false,
    }) {
      buttons.add(
        SizedBox(
          width: double.infinity,
          child: primary
              ? FilledButton.icon(
                  onPressed: onPressed,
                  icon: Icon(icon),
                  label: Text(label),
                )
              : OutlinedButton.icon(
                  onPressed: onPressed,
                  icon: Icon(icon),
                  label: Text(label),
                ),
        ),
      );
    }

    if (customer && status == 'ST-01') {
      if (b['reconfirmed'] != true) {
        add(
          'Reconfirm pickup',
          Icons.check_circle,
          () => _do(() => api.post('$_path/reconfirm'), 'Pickup reconfirmed'),
          primary: true,
        );
      }
      if (b['grace_minutes'] < 120) {
        add(
          'Request pickup grace',
          Icons.timer,
          () => _grace(b, request: true),
        );
      }
      add('Request cancellation', Icons.cancel, () => _cancel());
    }
    if (customer && status == 'ST-04' && b['review'] == null) {
      add('Write a review', Icons.star, () => _review(), primary: true);
    }
    if (owner && status == 'ST-02') {
      add('Resolve cancellation', Icons.rule, () => _settle(b), primary: true);
    }
    if (owner && status == 'ST-01') {
      add(
        'Pickup: verify ID, Cash and hand over',
        Icons.key,
        () => _handover(b, 'pickup'),
        primary: true,
      );
      add('Adjust pickup grace', Icons.timer, () => _grace(b));
      add('Change booking or vehicle', Icons.edit_calendar, () => _change(b));
    }
    if (api.isAdmin && ['ST-01', 'ST-02', 'ST-05', 'ST-06'].contains(status)) {
      final action = ['ST-01', 'ST-02'].contains(status) ? 'cancel' : 'restore';
      add('Admin: $action booking', Icons.rule, () async {
        final docs = (b['documents'] as List).cast<Map>();
        if (docs.isEmpty) {
          toast(context, 'Booking evidence is required.', error: true);
          return;
        }
        final evidence = await showDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: const Text('Select supporting evidence'),
            children: [
              for (final d in docs)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, d['id'].toString()),
                  child: Text("${d['kind']} · ${d['id']}"),
                ),
            ],
          ),
        );
        if (evidence == null || !context.mounted) return;
        final v = await askFields(
          context,
          title: 'Confirm $action booking',
          intro: 'This changes the reservation and records your decision. Cancellation releases the reservation and waives pending fees.',
          fields: [reasonField()],
        );
        if (v == null || !mounted) return;
        await _do(
          () => api.post('admin/$_path/intervene', {
            'action': action,
            'evidence': evidence,
            'reason': v['reason'],
          }),
          'Booking updated',
        );
      });
    }
    if (api.isAdmin && !owner && status == 'ST-01') {
      add('Approve grace above 120 min', Icons.timer, () => _grace(b));
    }
    if (owner && status == 'ST-03') {
      add(
        'Return: inspect and complete',
        Icons.assignment_turned_in,
        () => _handover(b, 'return'),
        primary: true,
      );
      add('Extend rental', Icons.more_time, () => _change(b));
    }
    if (owner && (status == 'ST-03' || status == 'ST-04')) {
      add('Record Cash', Icons.payments, () => _cash(b));
    }
    if (customer || owner) {
      add(
        'Report an issue to Admin',
        Icons.flag,
        () => _report(owner && b['review'] != null),
      );
    }
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Section(
      title: 'Actions',
      children: [
        for (final w in buttons)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: w),
      ],
    );
  }

  Future<void> _cancel() async {
    final quote = await api
        .get('$_path/cancellation-quote')
        .catchError((_) => null);
    if (!mounted || quote == null) return;
    if (quote['eligible'] != true) {
      return toast(context, 'Cancellation is no longer available', error: true);
    }
    final free = isZero(quote['fee']);
    final ok = await confirmDialog(
      context,
      'Request cancellation',
      free
          ? 'This vehicle\'s policy has no cancellation fee. Your booking will be cancelled immediately.'
          : 'The approved cancellation fee is ${usd(quote['fee'])}, paid in Cash to the Owner. The vehicle stays reserved '
                'until the Owner records your payment or waives the fee. If it is still unpaid at the pickup deadline, '
                'the booking becomes a No-show and your account is locked until an Administrator reviews it.',
      confirm: free ? 'Cancel booking' : 'Request cancellation',
    );
    if (ok) {
      await _do(
        () => api.post('$_path/cancel'),
        free ? 'Booking cancelled' : 'Cancellation requested',
      );
    }
  }

  Future<void> _review() async {
    var stars = 5;
    final text = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Review'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 1; i <= 5; i++)
                    IconButton(
                      tooltip: '$i stars',
                      onPressed: () => setState(() => stars = i),
                      icon: Icon(
                        i <= stars ? Icons.star : Icons.star_border,
                        color: Colors.amber.shade700,
                      ),
                    ),
                ],
              ),
              TextField(
                controller: text,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Comment (optional)',
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Reviews are published immediately and cannot be edited.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Publish'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await _do(
        () => api.post('$_path/review', {
          'stars': stars,
          'body': text.text.trim(),
        }),
        'Review published',
      );
    }
  }

  Future<void> _settle(Map b) async {
    final fee = usd(b['cancellation']?['fee']);
    final action = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Cancellation fee $fee'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'paid'),
            child: Text('I collected $fee in Cash'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'waived'),
            child: const Text('Waive the fee'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'withdrawn'),
            child: const Text(
              'Customer withdrew the cancellation (keep booking)',
            ),
          ),
        ],
      ),
    );
    if (action == null || !mounted) return;
    final values = await askFields(
      context,
      title: capitalize(action),
      fields: [
        FieldSpec(
          'evidence',
          action == 'paid'
              ? 'Receipt note'
              : (action == 'waived'
                    ? 'Reason for waiver'
                    : 'Customer agreement (Telegram/phone)'),
          lines: 2,
        ),
      ],
    );
    if (values != null) {
      await _do(
        () => api.post('$_path/settle', {
          'action': action,
          'evidence': values['evidence'],
        }),
        'Cancellation updated',
      );
    }
  }

  Future<void> _grace(Map b, {bool request = false}) async {
    final values = await askFields(
      context,
      title: 'Pickup grace',
      intro:
          'Current grace: ${b['grace_minutes']} minutes after '
          '${dateTime(b['pickup'])}. Owners may allow up to 120 minutes in total. More needs Administrator approval.',
      fields: [
        FieldSpec('minutes', 'Total grace minutes', number: true, initial: ''),
        reasonField('Customer request / reason'),
      ],
    );
    if (values == null || !mounted) return;
    final minutes = int.tryParse(values['minutes']!.split('.').first) ?? 0;
    if (request && minutes > 120) {
      toast(
        context,
        'Contact the Owner for an exception above 120 minutes.',
        error: true,
      );
      return;
    }
    final pending = minutes > 120 && !api.isAdmin;
    await _do(
      () async {
        final out = await api.post(
          request ? '$_path/grace-request' : '$_path/grace',
          {'minutes': minutes, 'reason': values['reason']},
        );
        if (out is Map && out['pending_admin'] == true && mounted) {
          toast(context, 'Sent to an Administrator for approval');
        }
      },
      request
          ? 'Request sent. Your deadline stays unchanged until approval.'
          : pending
          ? 'Awaiting Admin approval'
          : 'Grace updated',
    );
  }

  Future<void> _report(bool canReportReview) async {
    var kind = 'other';
    final kinds = {
      'refund': 'Refund not returned',
      'unpaid': 'Unpaid balance',
      'damage': 'Damage dispute',
      'correction': 'Wrong booking record',
      if (canReportReview) 'review': 'Report this review',
      'other': 'Other',
    };
    final text = TextEditingController();
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Report to Administrator'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: kind,
                items: [
                  for (final e in kinds.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => kind = v!),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: text,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: 'What happened?',
                  errorText: error,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                // The server needs at least 3 characters of detail.
                if (text.text.trim().length < 3) {
                  setState(
                    () => error =
                        'Describe what happened (at least 3 characters)',
                  );
                } else {
                  Navigator.pop(context, true);
                }
              },
              child: const Text('Send report'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await _do(
        () => api.post('$_path/reports', {
          'kind': kind,
          'reason': text.text.trim(),
        }),
        'Report sent. An Administrator will contact you.',
      );
    }
  }

  Future<void> _cash(Map b) async {
    final out = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => CashScreen(booking: b)),
    );
    if (out == true) _loader.currentState?.reload();
  }

  Future<void> _handover(Map b, String stage) async {
    final out = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => HandoverScreen(booking: b, stage: stage),
      ),
    );
    if (out == true) _loader.currentState?.reload();
  }

  Future<void> _change(Map b) async {
    final out = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ChangeScreen(booking: b)),
    );
    if (out == true) _loader.currentState?.reload();
  }
}

String ledgerLabel(dynamic kind) => switch (kind) {
  'received' => 'Cash received',
  'refunded' => 'Cash refunded',
  'late_charge' => 'Late charge',
  'damage_charge' => 'Damage charge',
  'fee_received' => 'Cancellation fee',
  'price_credit' => 'Agreed price reduction',
  _ => kind.toString(),
};

const documentKinds = {
  'NID': 'National ID',
  'passport': 'Passport',
  'license': 'Driving License',
  'consent': 'Customer agreement (consent)',
  'evidence': 'Other evidence',
};

/// Take a photo or choose a JPG/PNG/PDF and upload it as a private booking document.
Future<bool> uploadDocument(
  BuildContext context,
  String booking, {
  bool ownerCorrection = false,
  String? kind,
}) async {
  var chosenKind = kind ?? 'NID';
  final reason = TextEditingController();
  final source = await showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Add document'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<String>(
              initialValue: chosenKind,
              decoration: const InputDecoration(labelText: 'Document type'),
              items: [
                for (final e in documentKinds.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => chosenKind = v!),
            ),
            if (ownerCorrection) ...[
              const SizedBox(height: 12),
              TextField(
                controller: reason,
                decoration: const InputDecoration(
                  labelText: 'Reason (required for Owner uploads)',
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'JPG or PNG photo, up to 10 MB. Files are private to this booking.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(context, 'file'),
            icon: const Icon(Icons.folder),
            label: const Text('From gallery'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, 'camera'),
            icon: const Icon(Icons.photo_camera),
            label: const Text('Take photo'),
          ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return false;
  if (ownerCorrection && reason.text.trim().isEmpty) {
    toast(context, 'Owner uploads need a reason', error: true);
    return false;
  }
  String? name;
  Uint8List? bytes;
  if (source == 'camera') {
    final photo = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
      maxWidth: 2400,
    );
    if (photo == null) return false;
    name = photo.name.toLowerCase().endsWith('.png')
        ? photo.name
        : '${photo.name.split('.').first}.jpg';
    bytes = await photo.readAsBytes();
  } else {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
      maxWidth: 2400,
    );
    if (picked == null) return false;
    name = picked.name.toLowerCase().endsWith('.png')
        ? picked.name
        : '${picked.name.split('.').first}.jpg';
    bytes = await picked.readAsBytes();
  }
  if (bytes.length > 10 * 1024 * 1024) {
    if (context.mounted) {
      toast(context, 'File is larger than 10 MB', error: true);
    }
    return false;
  }
  if (!context.mounted) return false;
  return attempt(
    context,
    () => api.upload(
      booking,
      kind: chosenKind,
      bytes: bytes!,
      filename: name!,
      reason: reason.text.trim(),
    ),
    done: 'Document uploaded',
  );
}

Future<void> showDocument(BuildContext context, String booking, Map doc) async {
  try {
    final bytes = await api.download(booking, doc['id'].toString());
    if (!context.mounted) return;
    final ext = doc['mime'] == 'application/pdf'
        ? 'pdf'
        : doc['mime'] == 'image/png'
        ? 'png'
        : 'jpg';
    Future<void> save() async {
      await attempt(context, () async {
        final path = await FilePicker.saveFile(
          mimeType: doc['mime'] as String,
          dialogTitle: 'Save private document',
          fileName: 'RentGo-${doc["id"]}.$ext',
          bytes: bytes,
        );
        if (path != null && context.mounted) {
          toast(context, 'Document saved. Keep this copy private.');
        }
      });
    }

    if (ext == 'pdf') {
      await save();
      return;
    }
    await showDialog(
      context: context,
      builder: (context) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(documentKinds[doc['kind']] ?? doc['kind'].toString()),
              trailing: const CloseButton(),
            ),
            Flexible(child: InteractiveViewer(child: Image.memory(bytes))),
            TextButton(onPressed: save, child: const Text("Save private copy")),
          ],
        ),
      ),
    );
  } on ApiException catch (e) {
    if (context.mounted) toast(context, e.message, error: true);
  }
}

/// Owner pickup or return: identity, original document custody, condition and actual Cash.
class HandoverScreen extends StatefulWidget {
  const HandoverScreen({super.key, required this.booking, required this.stage});
  final Map booking;
  final String stage;

  @override
  State<HandoverScreen> createState() => _HandoverScreenState();
}

class _HandoverScreenState extends State<HandoverScreen> {
  final _form = GlobalKey<FormState>();
  late String _original =
      (widget.booking['handovers'] as List)
          .cast<Map>()
          .where((h) => h['kind'] == 'pickup')
          .map((h) => h['original_kind'].toString())
          .firstOrNull ??
      'NID';
  late final _cash = TextEditingController(
    text: isNegative(widget.booking['net_due'])
        ? '0'
        : (widget.booking['net_due'] ?? '0').toString(),
  );
  final _condition = TextEditingController();
  final _ack = TextEditingController();
  final _partial = TextEditingController();
  bool _verified = false;
  bool _busy = false;

  bool get _pickup => widget.stage == 'pickup';

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final ok = await attempt(
      context,
      () => api.post(
        'bookings/${widget.booking['id']}/handover/${widget.stage}',
        {
          'original': _original,
          'verified': true,
          'condition': _condition.text.trim(),
          'cash': _cash.text.trim().isEmpty ? '0' : _cash.text.trim(),
          'reason': _ack.text.trim(),
          'partial_agreement': _partial.text.trim(),
        },
      ),
      done: _pickup
          ? 'Vehicle handed over. Rental is Active.'
          : 'Return recorded. Rental is Completed.',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.booking;
    return Scaffold(
      appBar: AppBar(
        title: Text(_pickup ? 'Pickup and handover' : 'Return and inspection'),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            InfoRow('Rental total', usd(b['total'])),
            InfoRow(
              isNegative(b['net_due'])
                  ? 'Owner owes Customer'
                  : 'Still due from Customer',
              usd((b['net_due'] ?? '0').toString().replaceFirst('-', '')),
              strong: true,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _original,
              decoration: InputDecoration(
                labelText: _pickup
                    ? 'Original document received'
                    : 'Original document returned to Customer',
              ),
              items: const [
                DropdownMenuItem(value: 'NID', child: Text('National ID')),
                DropdownMenuItem(value: 'passport', child: Text('Passport')),
              ],
              onChanged: _pickup ? (v) => setState(() => _original = v!) : null,
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _verified,
              onChanged: (v) => setState(() => _verified = v!),
              title: Text(
                _pickup
                    ? 'I checked the original matches the uploaded ID${b['category'] == 'car' ? ' and Driving License' : ''}'
                    : 'I handed the same original document back to the Customer',
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _condition,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Vehicle condition'),
              validator: (v) =>
                  (v ?? '').trim().length < 2 ? 'Describe the condition' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _cash,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Cash actually received now (USD)',
                prefixText: '\$ ',
              ),
              validator: (v) =>
                  RegExp(r'^\d+(\.\d{1,2})?$').hasMatch((v ?? '').trim())
                  ? null
                  : 'Enter an amount, e.g. 12.50',
            ),
            if (_pickup) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _partial,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText:
                      'Partial Cash exception (only if not paid in full)',
                  helperText: 'Describe the face-to-face agreement for the remaining balance',
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _ack,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: _pickup
                    ? 'Customer acknowledgement / receipt note'
                    : 'Customer acknowledgement of document return',
              ),
              validator: (v) =>
                  (v ?? '').trim().length < 3 ? 'At least 3 characters' : null,
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy || !_verified ? null : _submit,
              child: Text(_pickup ? 'Confirm handover' : 'Confirm return'),
            ),
            if (!_pickup)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'The rental can be completed with an unpaid balance. Always return the original document, '
                  'even if Cash is still owed. Report unpaid balances to an Administrator.',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Owner Cash ledger entry: receipts, agreed charges, refunds and corrections.
class CashScreen extends StatefulWidget {
  const CashScreen({super.key, required this.booking});
  final Map booking;

  @override
  State<CashScreen> createState() => _CashScreenState();
}

class _CashScreenState extends State<CashScreen> {
  final _form = GlobalKey<FormState>();
  String _kind = 'received';
  int? _replaces;
  final _amount = TextEditingController();
  final _reason = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final b = widget.booking;
    final all = (b['ledger'] as List).cast<Map>();
    // An entry can be corrected once: hide entries that already have a reversing row.
    final corrected = {
      for (final l in all)
        if (l['reverses'] != null) l['reverses'],
    };
    final ledger = all
        .where(
          (l) =>
              l['reverses'] == null &&
              l['kind'] == _kind &&
              !corrected.contains(l['id']),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Record Cash')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            InfoRow(
              isNegative(b['net_due'])
                  ? 'Owner owes Customer'
                  : 'Customer owes Owner',
              usd((b['net_due'] ?? '0').toString().replaceFirst('-', '')),
              strong: true,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _kind,
              decoration: const InputDecoration(labelText: 'Type'),
              items: [
                for (final k in [
                  'received',
                  'refunded',
                  'late_charge',
                  'damage_charge',
                ])
                  DropdownMenuItem(value: k, child: Text(ledgerLabel(k))),
              ],
              onChanged: (v) => setState(() {
                _kind = v!;
                _replaces = null;
              }),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int?>(
              initialValue: _replaces,
              decoration: const InputDecoration(
                labelText: 'Correct an earlier entry (optional)',
              ),
              items: [
                const DropdownMenuItem(
                  value: null,
                  child: Text('No, this is a new entry'),
                ),
                for (final l in ledger)
                  DropdownMenuItem(
                    value: l['id'] as int,
                    child: Text(
                      '${usd(l['amount'])} on ${shortDate(l['at_time'])}',
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _replaces = v),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: _replaces == null
                    ? 'Amount (USD)'
                    : 'Correct amount (USD)',
                prefixText: '\$ ',
              ),
              validator: (v) =>
                  RegExp(r'^\d+(\.\d{1,2})?$').hasMatch((v ?? '').trim()) &&
                      double.parse(v!.trim()) > 0
                  ? null
                  : 'Enter an amount above 0',
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _reason,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Reason / agreement',
              ),
              validator: (v) =>
                  (v ?? '').trim().length < 3 ? 'At least 3 characters' : null,
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () async {
                if (!_form.currentState!.validate()) return;
                final ok = await attempt(
                  context,
                  () => api.post('bookings/${b['id']}/cash', {
                    'kind': _kind,
                    'amount': _amount.text.trim(),
                    'reason': _reason.text.trim(),
                    'replaces': ?_replaces,
                  }),
                  done: 'Cash recorded',
                );
                if (ok && context.mounted) Navigator.pop(context, true);
              },
              child: const Text('Save'),
            ),
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'Entries cannot be edited or deleted. A correction keeps the original and adds the right amount.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Owner modification, same-Owner replacement or Active extension, with Customer consent evidence.
class ChangeScreen extends StatefulWidget {
  const ChangeScreen({super.key, required this.booking});
  final Map booking;

  @override
  State<ChangeScreen> createState() => _ChangeScreenState();
}

class _ChangeScreenState extends State<ChangeScreen> {
  late final bool _active = widget.booking['status'] == 'ST-03';
  late String _vehicle = widget.booking['vehicle_id'].toString();
  late Moment _pickup = _moment(widget.booking['pickup']);
  late Moment _return = _moment(widget.booking['dropoff']);
  String _channel = 'Telegram';
  String? _evidence;
  final _reason = TextEditingController();

  static Moment _moment(dynamic iso) {
    final t = toLocal(iso);
    return Moment(DateTime(t.year, t.month, t.day), t.hour * 60 + t.minute);
  }

  Future<Map> _load() async {
    final vehicles = (await api.get('vehicles') as List)
        .cast<Map>()
        .where(
          (v) =>
              v['owner_id'] == api.myId &&
              v['listing'] == 'published' &&
              v['operational'] == 'available',
        )
        .toList();
    return {'vehicles': vehicles};
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.booking;
    final consents = (b['documents'] as List)
        .cast<Map>()
        .where((d) => d['kind'] == 'consent')
        .toList();
    return Scaffold(
      appBar: AppBar(title: Text(_active ? 'Extend rental' : 'Change booking')),
      body: Loader<Map>(
        load: _load,
        isEmpty: (_) => false,
        builder: (context, data, _) {
          final vehicles = (data['vehicles'] as List).cast<Map>();
          if (!vehicles.any((v) => v['id'] == _vehicle)) {
            vehicles.insert(0, {
              'id': _vehicle,
              'name': b['vehicle_name'],
              'rate': b['rate'],
            });
          }
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _active
                      ? 'Agree the new return time with the Customer by phone or Telegram first, and upload their agreement as a consent document.'
                      : 'Agree changes with the Customer first. Replacement vehicles must be your own published vehicles.',
                ),
              ),
              if (!_active)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: DropdownButtonFormField<String>(
                    initialValue: _vehicle,
                    decoration: const InputDecoration(labelText: 'Vehicle'),
                    items: [
                      for (final v in vehicles)
                        DropdownMenuItem(
                          value: v['id'].toString(),
                          child: Text('${v['name']} · ${usd(v['rate'])}/day'),
                        ),
                    ],
                    onChanged: (v) => setState(() => _vehicle = v!),
                  ),
                ),
              if (!_active)
                MomentPicker(
                  label: 'Pickup',
                  value: _pickup,
                  onChanged: (m) => setState(() => _pickup = m),
                ),
              MomentPicker(
                label: 'Return',
                value: _return,
                onChanged: (m) => setState(() => _return = m),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: _channel,
                      decoration: const InputDecoration(labelText: 'Agreed by'),
                      items: const [
                        DropdownMenuItem(
                          value: 'Telegram',
                          child: Text('Telegram'),
                        ),
                        DropdownMenuItem(value: 'phone', child: Text('Phone')),
                      ],
                      onChanged: (v) => setState(() => _channel = v!),
                    ),
                    const SizedBox(height: 12),
                    if (consents.isEmpty)
                      const Text(
                        'Upload the Customer\'s agreement (screenshot or photo) as a "consent" document on the booking first.',
                      )
                    else
                      DropdownButtonFormField<String>(
                        initialValue: _evidence,
                        decoration: const InputDecoration(
                          labelText: 'Customer consent document',
                        ),
                        items: [
                          for (final d in consents)
                            DropdownMenuItem(
                              value: d['id'].toString(),
                              child: Text(
                                'Consent · ${shortDate(d['created_at'])}',
                              ),
                            ),
                        ],
                        onChanged: (v) => setState(() => _evidence = v),
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _reason,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'What was agreed',
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _evidence == null
                          ? null
                          : () async {
                              if (_reason.text.trim().length < 3) {
                                return toast(
                                  context,
                                  'Describe what was agreed (at least 3 characters)',
                                  error: true,
                                );
                              }
                              final ok = await attempt(context, () async {
                                final out = await api.post(
                                  'bookings/${b['id']}/change',
                                  {
                                    'vehicle': _vehicle,
                                    'pickup': _active
                                        ? b['pickup']
                                        : _pickup.utc.toIso8601String(),
                                    'dropoff': _return.utc.toIso8601String(),
                                    'channel': _channel,
                                    'evidence': _evidence,
                                    'reason': _reason.text.trim(),
                                  },
                                );
                                if (context.mounted) {
                                  toast(
                                    context,
                                    'Saved. New total ${usd(out['total'])}',
                                  );
                                }
                              });
                              if (ok && context.mounted) {
                                Navigator.pop(context, true);
                              }
                            },
                      child: const Text('Save change'),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
