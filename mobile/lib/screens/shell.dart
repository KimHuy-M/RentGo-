import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../widgets.dart';
import 'admin.dart';
import 'bookings.dart';
import 'fleet.dart';
import 'home.dart';
import 'auth.dart';
import '../push.dart';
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
  late final AppLifecycleListener lifecycle;
  Future<void> sync() async {
    try {
      await registerPush();
    } catch (_) {
      /* Alerts remain accessible in the app. */
    }
  }

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: sync);
    sync();
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  List<_Tab> get _tabs => [
    const _Tab('Home', Icons.home, HomeScreen()),
    const _Tab('Search', Icons.search, SearchScreen()),
    const _Tab('Rentals', Icons.receipt_long, BookingsScreen()),
    if (api.isOwner) const _Tab('Fleet', Icons.garage, FleetScreen()),
    if (api.isAdmin)
      const _Tab('Admin', Icons.admin_panel_settings, AdminScreen()),

    const _Tab('Profile', Icons.person, AccountScreen()),
  ];

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    final index = _index.clamp(0, tabs.length - 1);
    return Scaffold(
      body: IndexedStack(
        index: index,
        children: [
          for (var i = 0; i < tabs.length; i++)
            if (i == 0 && index != 0) const SizedBox.shrink() else tabs[i].page,
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [
          for (final t in tabs)
            NavigationDestination(icon: Icon(t.icon), label: t.label),
        ],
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
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(
        children: [
          Section(
            title: me['display_name']?.toString() ?? '',
            children: [
              InfoRow('Phone', me['phone']?.toString() ?? ''),
              InfoRow(
                'Telegram',
                me['uses_telegram'] == true
                    ? 'Same as phone'
                    : (me['telegram_phone']?.toString() ?? 'Not provided'),
              ),
              InfoRow('Roles', api.roles.map(capitalize).join(', ')),
            ],
          ),
          ListTile(
            leading: const Icon(Icons.edit),
            title: const Text('Edit personal information'),
            onTap: () async {
              final values = await askFields(
                context,
                title: 'Personal information',
                intro: 'Your sign-in phone stays unchanged. Leave Telegram blank to remove it.',
                fields: [
                  FieldSpec(
                    'name',
                    'Display name',
                    initial: me['display_name'] ?? '',
                  ),
                  FieldSpec(
                    'telegram',
                    'Telegram phone',
                    required: false,
                    initial: me['uses_telegram'] == true
                        ? me['phone']
                        : me['telegram_phone'] ?? '',
                  ),
                ],
              );
              if (values == null || !context.mounted) return;
              final phone = values['telegram']?.trim() ?? '';
              await attempt(context, () async {
                api.me.value = Map<String, dynamic>.from(
                  await api.patch('me', {
                    'name': values['name'],
                    'telegram_phone': phone.isEmpty
                        ? null
                        : normalizePhone(phone),
                  }),
                );
              }, done: 'Profile saved');
            },
          ),
          ListTile(
            leading: const Icon(Icons.receipt_long),
            title: const Text('My bookings'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const BookingsScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.star_outline),
            title: const Text('My reviews'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const MyReviews()),
            ),
          ),
          const PushSettings(),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('Reset password'),
            subtitle: const Text('Reset by SMS and sign in again.'),
            onTap: () async {
              if (!await confirmDialog(
                    context,
                    'Reset password?',
                    'This signs you out before SMS recovery.',
                    confirm: 'Continue',
                  ) ||
                  !context.mounted) {
                return;
              }
              final nav = Navigator.of(context);
              if (!await attempt(context, disablePush)) return;
              await api.logout();
              if (nav.mounted) {
                await nav.push(
                  MaterialPageRoute<void>(builder: (_) => const RecoveryPage()),
                );
              }
            },
          ),
          const ExpansionTile(
            title: Text('Help and support'),
            children: [
              ListTile(
                title: Text(
                  'For rental help, open Rentals and select the booking. Contact the owner by phone or Telegram. For unresolved cash or refund issues, submit a report from the booking. Check Alerts on Home for updates.',
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Text(
              'RentGo Release 1 accepts Cash only, paid in person. Identity documents are private and '
              'deleted 90 days after a rental ends unless a dispute is open.',
            ),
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
            child: FilledButton.tonalIcon(
              onPressed: () async {
                try {
                  await disablePush();
                } catch (_) {
                  if (context.mounted) {
                    toast(
                      context,
                      "Could not unregister alerts. Disable notifications in device settings.",
                      error: true,
                    );
                  }
                }
                await api.logout();
              },
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
          ),
        ],
      ),
    );
  }
}
