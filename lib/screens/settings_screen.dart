import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../data/database.dart';
import '../main.dart';
import '../services/backup.dart';
import '../services/session.dart';
import 'ui.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const _fields = {
    'shopName': 'Shop name',
    'shopAddress': 'Address',
    'shopPhone': 'Phone',
    'shopTin': 'TIN',
    'receiptFooter': 'Receipt footer',
    'vatRate': 'VAT rate % (0 if not VAT-registered)',
    'termsDays': 'Default invoice terms (days)',
  };
  late final _ctrls = {
    for (final k in _fields.keys)
      k: TextEditingController(text: Session.settings[k] ?? ''),
  };
  late Future<List<File>> _backups = Backups.list();

  Future<void> _save() async {
    await db.saveSettings({
      for (final e in _ctrls.entries) e.key: e.value.text.trim(),
    });
    await Session.reload();
    if (mounted) showToast(context, 'Settings saved');
  }

  @override
  Widget build(BuildContext context) {
    return ScaffoldPage(
      header: const PageHeader(title: Text('Settings')),
      content: ListView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [
                    _displayCard(),
                    const SizedBox(height: 16),
                    _shopCard(),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  children: [
                    _usersCard(),
                    const SizedBox(height: 16),
                    _backupCard(),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _title(String t, [String? sub]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        t,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      if (sub != null)
        Text(sub, style: const TextStyle(color: kMuted, fontSize: 12)),
      const SizedBox(height: 12),
    ],
  );

  Widget _displayCard() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(
          'Display size',
          'Auto makes text and buttons bigger on larger screens.',
        ),
        ValueListenableBuilder<String>(
          valueListenable: Session.uiScale,
          builder: (_, mode, _) => ComboBox<String>(
            value: mode,
            isExpanded: true,
            items: const [
              ComboBoxItem(value: 'auto', child: Text('Auto (fit screen)')),
              ComboBoxItem(value: '1.0', child: Text('100%')),
              ComboBoxItem(value: '1.15', child: Text('115%')),
              ComboBoxItem(value: '1.3', child: Text('130%')),
              ComboBoxItem(value: '1.5', child: Text('150%')),
              ComboBoxItem(value: '1.75', child: Text('175%')),
            ],
            onChanged: (v) async {
              if (v == null) return;
              await db.saveSettings({'uiScale': v});
              await Session.reload();
            },
          ),
        ),
      ],
    ),
  );

  Widget _shopCard() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(
          'Shop details',
          'Printed on receipts, invoices and purchase orders.',
        ),
        for (final e in _fields.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: InfoLabel(
              label: e.value,
              child: TextBox(
                controller: _ctrls[e.key],
                inputFormatters: e.key == 'vatRate' || e.key == 'termsDays'
                    ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))]
                    : null,
              ),
            ),
          ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(onPressed: _save, child: const Text('Save')),
        ),
      ],
    ),
  );

  Widget _usersCard() => Panel(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _title(
                  'Users',
                  'Cashiers can use POS, Stock (view) and Invoices.',
                ),
              ),
              Button(
                onPressed: () => _userDialog(context),
                child: const Text('Add user'),
              ),
            ],
          ),
        ),
        const Divider(),
        StreamBuilder<List<User>>(
          stream: db.watchUsers(),
          builder: (_, snap) => Column(
            children: [
              for (final u in snap.data ?? const <User>[])
                ListRow(
                  onTap: () => _userDialog(context, existing: u),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          u.name,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                      ),
                      Pill(
                        u.role == 'admin' ? 'Admin' : 'Cashier',
                        u.role == 'admin' ? Tone.info : Tone.neutral,
                      ),
                      const SizedBox(width: 8),
                      if (!u.active) const Pill('Disabled', Tone.bad),
                      const SizedBox(width: 8),
                      const Icon(FluentIcons.edit, size: 14, color: kMuted),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _backupCard() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(
          'Backups',
          'An automatic backup is made every day the app opens. The last ${Backups.keep} are kept.',
        ),
        Row(
          children: [
            FilledButton(
              child: const Text('Back up now'),
              onPressed: () async {
                await Backups.create();
                setState(() => _backups = Backups.list());
                if (mounted) showToast(context, 'Backup created');
              },
            ),
            const SizedBox(width: 8),
            Button(
              child: const Text('Open backup folder'),
              onPressed: () async =>
                  Process.run('explorer', [(await Backups.dir()).path]),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Tip: copy this folder to a USB drive or Google Drive regularly.',
          style: TextStyle(color: kMuted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        FutureBuilder<List<File>>(
          future: _backups,
          builder: (_, snap) => Column(
            children: [
              for (final f in (snap.data ?? const <File>[]).take(8))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.basename(f.path),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      Text(
                        '${(f.lengthSync() / 1024).toStringAsFixed(0)} KB',
                        style: const TextStyle(fontSize: 12, color: kMuted),
                      ),
                      const SizedBox(width: 8),
                      HyperlinkButton(
                        child: const Text('Restore'),
                        onPressed: () => _restore(f),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  Future<void> _restore(File f) async {
    final ok = await confirm(
      context,
      'Restore this backup?',
      'All data will be replaced with ${p.basename(f.path)}. '
          'A backup of the current data is made first. The app will close; open it again afterwards.',
      action: 'Restore and close',
    );
    if (!ok) return;
    await Backups.restore(f);
    exit(0);
  }
}

Future<void> _userDialog(BuildContext context, {User? existing}) async {
  final u = existing;
  final name = TextEditingController(text: u?.name);
  final pin = TextEditingController();
  var role = u?.role ?? 'cashier';
  var active = u?.active ?? true;
  String? error;

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => ContentDialog(
        title: Text(u == null ? 'Add user' : 'Edit ${u.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null) ...[
              InfoBar(title: Text(error!), severity: InfoBarSeverity.error),
              const SizedBox(height: 10),
            ],
            InfoLabel(
              label: 'Name',
              child: TextBox(controller: name, autofocus: true),
            ),
            const SizedBox(height: 10),
            InfoLabel(
              label: u == null
                  ? 'PIN (4–8 digits)'
                  : 'New PIN (leave blank to keep)',
              child: PasswordBox(
                controller: pin,
                revealMode: PasswordRevealMode.peek,
              ),
            ),
            const SizedBox(height: 10),
            InfoLabel(
              label: 'Role',
              child: ComboBox<String>(
                value: role,
                isExpanded: true,
                items: const [
                  ComboBoxItem(value: 'cashier', child: Text('Cashier')),
                  ComboBoxItem(value: 'admin', child: Text('Admin')),
                ],
                onChanged: (v) => setLocal(() => role = v ?? role),
              ),
            ),
            if (u != null) ...[
              const SizedBox(height: 12),
              Checkbox(
                checked: active,
                content: const Text('Active'),
                onChanged: (v) => setLocal(() => active = v ?? true),
              ),
            ],
          ],
        ),
        actions: [
          Button(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            child: const Text('Save'),
            onPressed: () async {
              final n = name.text.trim();
              final pinText = pin.text.trim();
              if (n.isEmpty) return setLocal(() => error = 'Name is required.');
              if ((u == null || pinText.isNotEmpty) &&
                  !RegExp(r'^\d{4,8}$').hasMatch(pinText)) {
                return setLocal(() => error = 'PIN must be 4–8 digits.');
              }
              final admins = (await db.watchUsers().first).where(
                (x) => x.role == 'admin' && x.active && x.id != u?.id,
              );
              if (u != null &&
                  u.role == 'admin' &&
                  (role != 'admin' || !active) &&
                  admins.isEmpty) {
                return setLocal(
                  () => error = 'Keep at least one active admin.',
                );
              }
              final data = UsersCompanion(
                name: Value(n),
                role: Value(role),
                active: Value(active),
                pinHash: pinText.isEmpty
                    ? const Value.absent()
                    : Value(hashPin(pinText)),
              );
              try {
                if (u == null) {
                  await db.into(db.users).insert(data);
                } else {
                  await (db.update(
                    db.users,
                  )..where((t) => t.id.equals(u.id))).write(data);
                }
                if (ctx.mounted) Navigator.pop(ctx);
              } catch (_) {
                setLocal(() => error = 'A user with that name already exists.');
              }
            },
          ),
        ],
      ),
    ),
  );
}
