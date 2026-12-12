import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'format.dart';

/// Loads data with loading, error-with-retry and empty states (Notion 06 §6).
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder, this.empty = 'Nothing here yet', this.isEmpty});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;
  final String empty;
  final bool Function(T data)? isEmpty;

  @override
  State<Loader<T>> createState() => LoaderState<T>();
}

class LoaderState<T> extends State<Loader<T>> {
  late Future<T> _future = widget.load();

  Future<void> reload() async {
    final next = widget.load();
    setState(() {
      _future = next;
    });
    try {
      await next;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<T>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Message(icon: Icons.cloud_off, text: snap.error.toString(), action: 'Try again', onAction: reload);
        }
        final data = snap.data as T;
        final empty = widget.isEmpty?.call(data) ?? (data is List && data.isEmpty);
        if (empty) {
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(children: [const SizedBox(height: 120), Message(icon: Icons.inbox_outlined, text: widget.empty)]),
          );
        }
        return RefreshIndicator(onRefresh: reload, child: widget.builder(context, data, reload));
      },
    );
  }
}

class Message extends StatelessWidget {
  const Message({super.key, required this.icon, required this.text, this.action, this.onAction});
  final IconData icon;
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 48, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 12), FilledButton.tonal(onPressed: onAction, child: Text(action!))],
        ]),
      ),
    );
  }
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key});
  final String status;

  @override
  Widget build(BuildContext context) {
    final color = statusColor(status, Theme.of(context).colorScheme);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(20)),
      child: Text('$status · ${statusLabels[status] ?? status}',
          style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 12)),
    );
  }
}

class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.secondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: c.withValues(alpha: .12), borderRadius: BorderRadius.circular(6)),
      child: Text(text, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

class Section extends StatelessWidget {
  const Section({super.key, required this.title, required this.children, this.trailing});
  final String title;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
            ?trailing,
          ]),
          const SizedBox(height: 8),
          ...children,
        ]),
      ),
    );
  }
}

class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key, this.strong = false, this.color});
  final String label;
  final String value;
  final bool strong;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 2, child: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant))),
        Expanded(
          flex: 3,
          child: Text(value,
              textAlign: TextAlign.right,
              style: TextStyle(fontWeight: strong ? FontWeight.bold : FontWeight.w500, color: color)),
        ),
      ]),
    );
  }
}

/// Authenticated catalogue image that keeps the bearer token out of public URLs.
class VehiclePhoto extends StatefulWidget {
  const VehiclePhoto({super.key, required this.vehicle, required this.photo, this.width = 180, this.height = 128});
  final String vehicle;
  final int photo;
  final double width;
  final double height;

  @override
  State<VehiclePhoto> createState() => _VehiclePhotoState();
}

class _VehiclePhotoState extends State<VehiclePhoto> {
  late Future<Uint8List> _image;

  @override
  void initState() {
    super.initState();
    _image = api.downloadVehiclePhoto(widget.vehicle, widget.photo);
  }

  @override
  void didUpdateWidget(covariant VehiclePhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.vehicle != widget.vehicle || oldWidget.photo != widget.photo) {
      _image = api.downloadVehiclePhoto(widget.vehicle, widget.photo);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: FutureBuilder<Uint8List>(
          future: _image,
          builder: (context, snapshot) {
            if (snapshot.hasData) return Image.memory(snapshot.data!, fit: BoxFit.cover);
            if (snapshot.hasError) return ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest, child: const Icon(Icons.broken_image_outlined));
            return ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest, child: const Center(child: CircularProgressIndicator()));
          },
        ),
      ),
    );
  }
}

void toast(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(text),
    backgroundColor: error ? Theme.of(context).colorScheme.error : null,
  ));
}

/// Runs an API action, shows its error, and reports success.
Future<bool> attempt(BuildContext context, Future<void> Function() action, {String? done}) async {
  try {
    await action();
    if (context.mounted && done != null) toast(context, done);
    return true;
  } on ApiException catch (e) {
    if (context.mounted) toast(context, e.message, error: true);
  } catch (e) {
    if (context.mounted) toast(context, 'Something went wrong: $e', error: true);
  }
  return false;
}

/// A dialog with form fields; returns the values or null when cancelled.
Future<Map<String, String>?> askFields(BuildContext context,
    {required String title, String? intro, required List<FieldSpec> fields, String confirm = 'Save'}) {
  final controllers = {for (final f in fields) f.key: TextEditingController(text: f.initial)};
  final formKey = GlobalKey<FormState>();
  return showDialog<Map<String, String>>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Form(
        key: formKey,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (intro != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(intro)),
            for (final f in fields)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextFormField(
                  controller: controllers[f.key],
                  keyboardType: f.number ? const TextInputType.numberWithOptions(decimal: true) : null,
                  maxLines: f.lines,
                  decoration: InputDecoration(labelText: f.label, helperText: f.helper, border: const OutlineInputBorder()),
                  validator: (v) {
                    final text = v?.trim() ?? '';
                    if (f.required && text.length < f.minLength) {
                      return f.minLength > 1 ? 'At least ${f.minLength} characters' : 'Required';
                    }
                    if (f.number && text.isNotEmpty && !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(text)) {
                      return 'Use a number with up to 2 decimals';
                    }
                    return null;
                  },
                ),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (formKey.currentState!.validate()) {
              Navigator.pop(context, {for (final e in controllers.entries) e.key: e.value.text.trim()});
            }
          },
          child: Text(confirm),
        ),
      ],
    ),
  );
}

class FieldSpec {
  const FieldSpec(this.key, this.label,
      {this.initial = '', this.helper, this.number = false, this.required = true, this.lines = 1, this.minLength = 1});
  final String key;
  final String label;
  final String initial;
  final String? helper;
  final bool number;
  final bool required;
  final int lines;
  final int minLength;
}

/// Reason fields on the server need at least 3 characters.
FieldSpec reasonField([String label = 'Reason']) => FieldSpec('reason', label, lines: 2, minLength: 3);

Future<bool> confirmDialog(BuildContext context, String title, String body, {String confirm = 'Confirm'}) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Back')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(confirm)),
          ],
        ),
      ) ??
      false;
}
