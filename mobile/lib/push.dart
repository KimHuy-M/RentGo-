import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'widgets.dart';

const channel = MethodChannel('rentgo/push');
const enabled = bool.fromEnvironment('RENTGO_PUSH');
String key(String user) => 'push.device.$user';

Future<void> disablePush() async {
  final prefs = await SharedPreferences.getInstance();
  final id = api.myId;
  final token = prefs.getString(key(id));
  if (token == null || id.isEmpty) return;
  await api.removeDevice(token);
  await prefs.remove(key(id));
}

Future<void> registerPush({bool request = false}) async {
  if (!enabled) return;
  final id = api.myId;
  final prefs = await SharedPreferences.getInstance();
  final old = prefs.getString(key(id));
  if (id.isEmpty || (!request && old == null)) return;
  final token = await channel
      .invokeMethod<String>('token', request)
      .timeout(const Duration(seconds: 45));
  if (api.myId != id || token == null) return;
  if (!request && prefs.getString(key(id)) != old) return;
  await api.put('device', {'token': token});
  await prefs.setString(key(id), token);
  if (old != null && old != token && api.myId == id) {
    await api.removeDevice(old);
  }
}

class PushSettings extends StatefulWidget {
  const PushSettings({super.key});
  @override
  State<PushSettings> createState() => _PushState();
}

class _PushState extends State<PushSettings> {
  bool busy = false;
  @override
  Widget build(BuildContext context) => FutureBuilder<SharedPreferences>(
    future: SharedPreferences.getInstance(),
    builder: (context, s) {
      final on = s.data?.containsKey(key(api.myId)) ?? false;
      return SwitchListTile(
        title: const Text('Device notifications'),
        subtitle: Text(
          enabled ? 'Receive private alerts on this device.' : 'Device delivery is not configured. Open Alerts on Home for updates.',
        ),
        value: on && enabled,
        onChanged: !enabled || busy || !s.hasData
            ? null
            : (value) async {
                setState(() => busy = true);
                await attempt(context, () async {
                  if (value) {
                    await registerPush(request: true);
                  } else {
                    await disablePush();
                  }
                });
                if (mounted) setState(() => busy = false);
              },
      );
    },
  );
}
