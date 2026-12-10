import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../widgets.dart';
import 'bookings.dart';
import 'fleet.dart';
import 'search.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final _loader = GlobalKey<LoaderState<List>>();

  Future<void> _open(Map n) async {
    if (n['read_at'] == null) await api.post('notifications/${n['id']}/read').catchError((_) => null);
    final link = n['link']?.toString() ?? '';
    if (!mounted) return;
    final id = link.split('/').last;
    if (link.startsWith('/bookings/')) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => BookingScreen(id: id)));
    } else if (link.startsWith('/vehicles/')) {
      // Listing and fee decisions go to the Owner; others see the public vehicle page.
      await Navigator.push(context, MaterialPageRoute(builder: (_) => api.roles.contains('owner') ? OwnerVehicleScreen(id: id) : VehicleScreen(id: id)));
    }
    _loader.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Alerts'), actions: [
        TextButton(
          onPressed: () async {
            await attempt(context, () => api.post('notifications/read-all'));
            _loader.currentState?.reload();
          },
          child: const Text('Mark all read'),
        ),
      ]),
      body: Loader<List>(
        key: _loader,
        load: () async => await api.get('notifications') as List,
        empty: 'No notifications yet',
        builder: (context, items, _) => ListView.separated(
          itemCount: items.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, i) {
            final n = items[i] as Map;
            final unread = n['read_at'] == null;
            return ListTile(
              leading: Icon(unread ? Icons.circle : Icons.circle_outlined,
                  size: 12, color: unread ? Theme.of(context).colorScheme.primary : null),
              title: Text(n['body'].toString(), style: TextStyle(fontWeight: unread ? FontWeight.bold : null)),
              subtitle: Text(dateTime(n['created_at'])),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(n),
            );
          },
        ),
      ),
    );
  }
}
