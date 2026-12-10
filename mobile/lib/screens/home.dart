import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../widgets.dart';
import 'admin.dart';
import 'bookings.dart';
import 'fleet.dart';
import 'notifications.dart';
import 'search.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, this.load});
  final Future<Map> Function()? load;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('RentGo')),
    body: Loader<Map>(
      load: load ?? (() async => await api.get('dashboard') as Map),
      builder: (context, d, reload) {
        Future<void> open(Widget page) async {
          await Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => page),
          );
          if (context.mounted) await reload();
        }

        Widget heading(String s) => Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 10),
          child: Text(s, style: Theme.of(context).textTheme.titleLarge),
        );
        Widget action(String title, IconData icon, Widget page) => Card(
          child: ListTile(
            leading: Icon(icon),
            title: Text(title),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => open(page),
          ),
        );
        Widget stats(Map<String, Object?> values) => LayoutBuilder(
          builder: (context, size) => Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final entry in values.entries)
                SizedBox(
                  width: size.maxWidth < 290
                      ? size.maxWidth
                      : (size.maxWidth - 10) / 2,
                  child: Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(entry.key),
                          Text(
                            entry.value.toString(),
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
        final o = d['owner'], a = d['admin'];
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text("Welcome, ${api.me.value?['display_name']}"),
              subtitle: const Text('Your ride, your way.'),
              trailing: IconButton(
                tooltip: 'Alerts',
                icon: Badge(
                  isLabelVisible: d['unread'] > 0,
                  label: Text("${d['unread']}"),
                  child: const Icon(Icons.notifications_outlined),
                ),
                onPressed: () => open(const NotificationsScreen()),
              ),
            ),
            if (a != null) ...[
              heading('Admin dashboard'),
              stats({
                'Users': a['users'],
                'Vehicles': a['vehicles'],
                'Bookings': a['bookings'],
                'Published reviews': a['reviews'],
              }),
              action(
                'Customers and owners',
                Icons.people,
                const AdminScreen(initialTab: 2),
              ),
              action(
                'Review vehicle listings',
                Icons.directions_car,
                const AdminScreen(),
              ),
              action(
                "Open reports · ${a['reports']}",
                Icons.support_agent,
                const AdminScreen(initialTab: 1),
              ),
            ],
            if (o != null) ...[
              heading('Owner dashboard'),
              stats({
                'Total vehicles': o['vehicles'],
                'Active bookings': o['active'],
                'Pending cancellations': o['pending'],
                'Net cash this month': usd(o['cash']),
              }),
              action('Manage vehicles', Icons.garage, const FleetScreen()),
              action(
                'Bookings, cash and handover',
                Icons.key,
                const BookingsScreen(),
              ),
            ],
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xff152641), Color(0xff1769ed)],
                ),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Move freely.',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Text(
                    'Find a motorcycle, car or bicycle for your next trip.',
                    style: TextStyle(color: Colors.white),
                  ),
                  const SizedBox(height: 18),
                  FilledButton.tonalIcon(
                    onPressed: () => open(const SearchScreen()),
                    icon: const Icon(Icons.search),
                    label: const Text('Search vehicles'),
                  ),
                ],
              ),
            ),
            heading('Browse by vehicle type'),
            Wrap(
              spacing: 8,
              children: [
                for (final c in ['motorcycle', 'car', 'bicycle'])
                  ActionChip(
                    avatar: Icon(categoryIcon(c)),
                    label: Text('${capitalize(c)}s'),
                    onPressed: () => open(SearchScreen(category: c)),
                  ),
              ],
            ),
            heading('Explore vehicles'),
            const Text('Check your dates to confirm availability.'),
            if ((d['vehicles'] as List).isEmpty)
              const Text('No published vehicles to show yet.'),
            for (final v in d['vehicles'])
              Card(
                child: ListTile(
                  leading: CircleAvatar(
                    child: Icon(categoryIcon(v['category'])),
                  ),
                  title: Text(v['name']),
                  subtitle: Text(
                    "${v['location']}${v['rating'] == null ? '' : ' · ★ ${v['rating']}'}",
                  ),
                  trailing: Text("${usd(v['rate'])}/day"),
                  onTap: () => open(VehicleScreen(id: v['id'])),
                ),
              ),
            TextButton(
              onPressed: () => open(const SearchScreen()),
              child: const Text('View all vehicles'),
            ),
          ],
        );
      },
    ),
  );
}

class MyReviews extends StatelessWidget {
  const MyReviews({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My reviews')),
    body: Loader<List>(
      load: () async => (await api.get('dashboard'))['reviews'] as List,
      empty: 'No reviews yet',
      builder: (context, rows, reload) => ListView(
        children: [
          for (final r in rows)
            ListTile(
              title: Text("${r['name']} · ${r['stars']}/5"),
              subtitle: Text(
                "${r['body'] ?? ''}${r['hidden'] == true ? ' (hidden)' : ''}",
              ),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => BookingScreen(id: r['booking_id']),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
