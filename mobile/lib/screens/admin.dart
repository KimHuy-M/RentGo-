import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../widgets.dart';
import 'auth.dart';
import 'bookings.dart';
import 'search.dart';

/// Administrator dashboard: listing and fee moderation, reports, and accounts.
class AdminScreen extends StatelessWidget {
  const AdminScreen({super.key,this.initialTab=0}); final int initialTab;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,initialIndex:initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Administration'),
          bottom: const TabBar(tabs: [Tab(text: 'Listings'), Tab(text: 'Reports'), Tab(text: 'Accounts')]),
        ),
        body: const TabBarView(children: [_Listings(), _Reports(), _Accounts()]),
      ),
    );
  }
}

class _Listings extends StatefulWidget {
  const _Listings();

  @override
  State<_Listings> createState() => _ListingsState();
}

class _ListingsState extends State<_Listings> {
  final _loader = GlobalKey<LoaderState<List>>();

  Future<void> _do(Future<void> Function() action, String done) async {
    if (await attempt(context, action, done: done)) _loader.currentState?.reload();
  }

  Future<void> _decide(Map v) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(title: Text(v['name'].toString()), children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'approve'), child: Text('Publish with ${pct(v['pending_percent'])} cancellation fee')),
        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'returned'), child: const Text('Return to Owner for changes')),
        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'rejected'), child: const Text('Reject')),
        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'view'), child: const Text('View details')),
      ]),
    );
    if (choice == null || !mounted) return;
    if (choice == 'view') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => VehicleScreen(id: v['id'].toString())));
    } else if (choice == 'approve') {
      await _do(() => api.post('admin/vehicles/${v['id']}/approve'), 'Published');
    } else {
      final values = await askFields(context, title: capitalize(choice), fields: [reasonField('Reason for the Owner')]);
      if (values != null) await _do(() => api.post('admin/vehicles/${v['id']}/decision', {'decision': choice, 'reason': values['reason']}), 'Owner notified');
    }
  }

  Future<void> _fee(Map v) async {
    final approve = await showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('${v['name']}: ${pct(v['percent'])} → ${pct(v['pending_percent'])}'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(context, true), child: const Text('Approve for future bookings')),
          SimpleDialogOption(onPressed: () => Navigator.pop(context, false), child: const Text('Reject')),
        ],
      ),
    );
    if (approve == null || !mounted) return;
    final values = await askFields(context, title: approve ? 'Approve fee' : 'Reject fee', fields: [reasonField()]);
    if (values != null) {
      await _do(() => api.post('admin/vehicles/${v['id']}/fee-policy', {'approve': approve, 'reason': values['reason']}), 'Decision saved');
    }
  }

  Future<void> _hide(Map v) async {
    final values = await askFields(context, title: 'Hide ${v['name']}', fields: [reasonField()]);
    if (values != null) await _do(() => api.post('admin/vehicles/${v['id']}/decision', {'decision': 'hidden', 'reason': values['reason']}), 'Listing hidden');
  }

  @override
  Widget build(BuildContext context) {
    return Loader<List>(
      key: _loader,
      load: () async => await api.get('vehicles') as List,
      empty: 'No vehicles yet',
      builder: (context, all, _) {
        final pending = all.where((v) => v['listing'] == 'pending').toList();
        final fees = all.where((v) => v['listing'] == 'published' && v['pending_percent'] != null).toList();
        final published = all.where((v) => v['listing'] == 'published').toList();
        Widget tile(Map v, String subtitle, VoidCallback onTap) => ListTile(
              leading: CircleAvatar(child: Icon(categoryIcon(v['category']))),
              title: Text(v['name'].toString()),
              subtitle: Text(subtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: onTap,
            );
        return ListView(children: [
          ListTile(title: Text('Waiting for review (${pending.length})', style: Theme.of(context).textTheme.titleMedium)),
          if (pending.isEmpty) const ListTile(title: Text('Nothing to review')),
          for (final v in pending) tile(v, '${usd(v['rate'])}/day · fee ${pct(v['pending_percent'])} · ${v['location']}', () => _decide(v)),
          const Divider(),
          ListTile(title: Text('Cancellation fee changes (${fees.length})', style: Theme.of(context).textTheme.titleMedium)),
          if (fees.isEmpty) const ListTile(title: Text('Nothing to review')),
          for (final v in fees) tile(v, 'Current ${pct(v['percent'])} → proposed ${pct(v['pending_percent'])}', () => _fee(v)),
          const Divider(),
          ListTile(title: Text('Published (${published.length})', style: Theme.of(context).textTheme.titleMedium)),
          for (final v in published) tile(v, '${usd(v['rate'])}/day · ${v['operational']}', () => _hide(v)),
        ]);
      },
    );
  }
}

class _Reports extends StatefulWidget {
  const _Reports();

  @override
  State<_Reports> createState() => _ReportsState();
}

class _ReportsState extends State<_Reports> {
  final _loader = GlobalKey<LoaderState<List>>();

  Future<void> _resolve(Map r) async {
    var channel = 'Telegram';
    var close = false;
    bool? hide;
    final notes = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('Report #${r['id']} · ${r['kind']}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r['details'].toString()),
              if (r['outcome'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Last note: ${r['outcome']}')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: channel,
                decoration: const InputDecoration(labelText: 'Contact made by'),
                items: const [
                  DropdownMenuItem(value: 'Telegram', child: Text('Telegram')),
                  DropdownMenuItem(value: 'phone', child: Text('Phone')),
                  DropdownMenuItem(value: 'internal', child: Text('Internal review only')),
                ],
                onChanged: (v) => setState(() => channel = v!),
              ),
              const SizedBox(height: 12),
              TextField(controller: notes, maxLines: 3, decoration: const InputDecoration(labelText: 'Notes / outcome for the reporter')),
              if (r['kind'] == 'review')
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Hide the review'),
                  value: hide ?? false,
                  onChanged: (v) => setState(() => hide = v),
                ),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Close the case'), value: close, onChanged: (v) => setState(() => close = v)),
            ]),
          ),
          actions: [
            if (r['booking_id'] != null)
              TextButton(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => BookingScreen(id: r['booking_id'].toString()))),
                child: const Text('Open booking'),
              ),
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final saved = await attempt(context, () => api.post('admin/reports/${r['id']}', {
          'channel': channel,
          'reason': notes.text.trim(),
          'close': close,
          'hide_review': ?(r['kind'] == 'review' ? (hide ?? false) : null),
        }), done: 'Case updated. The reporter was notified.');
    if (saved) _loader.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    return Loader<List>(
      key: _loader,
      load: () async => await api.get('reports') as List,
      empty: 'No reports',
      builder: (context, items, _) => ListView.separated(
        itemCount: items.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, i) {
          final r = items[i] as Map;
          final open = r['state'] != 'closed';
          return ListTile(
            leading: Icon(open ? Icons.report : Icons.check_circle, color: open ? Colors.orange.shade800 : Colors.green),
            title: Text('${capitalize(r['kind'].toString())} · #${r['id']}'),
            subtitle: Text('${r['details']}\n${dateTime(r['created_at'])}', maxLines: 3, overflow: TextOverflow.ellipsis),
            isThreeLine: true,
            onTap: open ? () => _resolve(r) : null,
          );
        },
      ),
    );
  }
}

class _Accounts extends StatefulWidget {
  const _Accounts();

  @override
  State<_Accounts> createState() => _AccountsState();
}

class _AccountsState extends State<_Accounts> {
  final _phone = TextEditingController();
  Future<List>? _results;

  void _search() {
    final query = normalizePhone(_phone.text);
    if (query.length < 5) return;
    setState(() {
      _results = api.get('admin/accounts', {'phone': query}).then((v) => v as List);
    });
  }

  Future<void> _manage(Map a) async {
    final roles = List<String>.from(a['roles'] as List);
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(title: Text('${a['display_name']} · ${a['phone']}'), children: [
        if (!roles.contains('owner'))
          SimpleDialogOption(onPressed: () => Navigator.pop(context, 'owner'), child: const Text('Enable Owner access')),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, a['locked'] == true ? 'unlock' : 'lock'),
          child: Text(a['locked'] == true ? 'Unlock account after review' : 'Suspend (lock) account'),
        ),
        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'history'), child: const Text('Lock history')),
      ]),
    );
    if (choice == null || !mounted) return;
    if (choice == 'owner') {
      if (await attempt(context, () => api.put('admin/owners/${a['id']}'), done: 'Owner access enabled')) _search();
    } else if (choice == 'history') {
      final history = await api.get('admin/accounts/${a['id']}/access').catchError((_) => []) as List;
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Lock history'),
          content: Text(history.isEmpty
              ? 'No lock events'
              : history.map((h) => '${dateTime(h['at_time'])}: ${h['action']} (${h['actor'] == null ? 'System' : 'Admin'})\n${h['reason']}').join('\n\n')),
        ),
      );
    } else {
      final values = await askFields(context, title: choice == 'lock' ? 'Suspend account' : 'Unlock account',
          intro: 'Existing bookings are not cancelled automatically.', fields: [reasonField()]);
      if (values == null || !mounted) return;
      if (await attempt(context, () => api.put('admin/accounts/${a['id']}/access', {'locked': choice == 'lock', 'reason': values['reason']}),
          done: choice == 'lock' ? 'Account locked' : 'Account unlocked')) {
        _search();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        Expanded(
          child: TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone number (or its start)'),
            onSubmitted: (_) => _search(),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(tooltip: 'Search', onPressed: _search, icon: const Icon(Icons.search)),
      ]),
      if (_results != null)
        FutureBuilder<List>(
          future: _results,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
            if (snap.hasError) return Message(icon: Icons.error, text: snap.error.toString());
            if (snap.data!.isEmpty) return const Message(icon: Icons.person_search, text: 'No accounts found');
            return Column(children: [
              for (final a in snap.data!)
                ListTile(
                  leading: Icon(a['locked'] == true ? Icons.lock : Icons.person),
                  title: Text(a['display_name'].toString()),
                  subtitle: Text('${a['phone']} · ${(a['roles'] as List).map((r) => capitalize(r.toString())).join(', ')}'),
                  trailing: const Icon(Icons.more_vert),
                  onTap: () => _manage(a),
                ),
            ]);
          },
        ),
    ]);
  }
}
