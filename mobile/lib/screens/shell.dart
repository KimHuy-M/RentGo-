import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../widgets.dart';
import 'admin.dart';
import 'bookings.dart';
import 'fleet.dart';
import 'notifications.dart';
import 'search.dart';

/// Bottom navigation chosen from the account's roles (Customer, Owner, Admin).
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _Tab {
  const _Tab(this.label, this.icon, this.page);
  final String label;
  final IconData icon;
  final Widget page;
}

class _ShellState extends State<Shell> {
  int _index = 0;

  List<_Tab> get _tabs => [
        const _Tab('Explore', Icons.search, SearchScreen()),
        const _Tab('Rentals', Icons.receipt_long, BookingsScreen()),
        if (api.isOwner) const _Tab('Fleet', Icons.garage, FleetScreen()),
        if (api.isAdmin) const _Tab('Admin', Icons.admin_panel_settings, AdminScreen()),
        const _Tab('Alerts', Icons.notifications, NotificationsScreen()),
        const _Tab('Account', Icons.person, AccountScreen()),
      ];

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    final index = _index.clamp(0, tabs.length - 1);
    return Scaffold(
      body: IndexedStack(index: index, children: [for (final t in tabs) t.page]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [for (final t in tabs) NavigationDestination(icon: Icon(t.icon), label: t.label)],
      ),
    );
  }
}

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final me = api.me.value ?? {};
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(children: [
        Section(title: me['display_name']?.toString() ?? '', children: [
          InfoRow('Phone', me['phone']?.toString() ?? ''),
          InfoRow('Telegram', me['uses_telegram'] == true ? 'Same as phone' : (me['telegram_phone']?.toString() ?? 'Not provided')),
          InfoRow('Roles', api.roles.map(capitalize).join(', ')),
        ]),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: Text('RentGo Release 1 accepts Cash only, paid in person. Identity documents are private and '
              'deleted 90 days after a rental ends unless a dispute is open.'),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: OutlinedButton.icon(
            onPressed: () async {
              await api.refreshMe().catchError((_) {});
            },
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh roles'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton.tonalIcon(onPressed: api.logout, icon: const Icon(Icons.logout), label: const Text('Sign out')),
        ),
      ]),
    );
  }
}
