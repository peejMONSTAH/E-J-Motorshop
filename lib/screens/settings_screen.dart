import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';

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
                    const _PosSettingsCard(),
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
          const SizedBox(height: 16),
          const _AuditCard(),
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

/// Receipt printer, auto-print and the cashier discount limit.
class _PosSettingsCard extends StatefulWidget {
  const _PosSettingsCard();

  @override
  State<_PosSettingsCard> createState() => _PosSettingsCardState();
}

class _PosSettingsCardState extends State<_PosSettingsCard> {
  late final _limit = TextEditingController(
    text: Session.maxCashierDiscountPct.toStringAsFixed(0),
  );
  late Future<List<Printer>> _printers = Printing.listPrinters();

  Future<void> _save(Map<String, String> v) async {
    await db.saveSettings(v);
    await Session.reload();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Point of Sale',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const Text(
            'Receipt printing and what cashiers may do without an admin.',
            style: TextStyle(color: kMuted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          FutureBuilder<List<Printer>>(
            future: _printers,
            builder: (_, snap) {
              final printers = snap.data ?? const <Printer>[];
              final current = Session.receiptPrinter;
              final names = {
                for (final p in printers) p.name,
                if (current.isNotEmpty) current,
              };
              return Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: InfoLabel(
                      label: 'Receipt printer',
                      child: ComboBox<String>(
                        value: current,
                        isExpanded: true,
                        items: [
                          const ComboBoxItem(
                            value: '',
                            child: Text('Ask every time (print dialog)'),
                          ),
                          for (final n in names)
                            ComboBoxItem(
                              value: n,
                              child: Text(n, overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: (v) => _save({'receiptPrinter': v ?? ''}),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: 'Refresh printer list',
                    child: IconButton(
                      icon: const Icon(FluentIcons.sync, size: 14),
                      onPressed: () =>
                          setState(() => _printers = Printing.listPrinters()),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          ToggleSwitch(
            checked: Session.autoPrintReceipt,
            content: const Text(
              'Print the receipt automatically after each sale',
            ),
            onChanged: Session.receiptPrinter.isEmpty
                ? null
                : (v) => _save({'autoPrintReceipt': '$v'}),
          ),
          if (Session.receiptPrinter.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'Choose a receipt printer first.',
                style: TextStyle(fontSize: 12, color: kMuted),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(
                width: 120,
                child: InfoLabel(
                  label: 'Cashier discount limit (%)',
                  child: TextBox(
                    controller: _limit,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Button(
                child: const Text('Save'),
                onPressed: () async {
                  await _save({
                    'maxCashierDiscountPct':
                        '${double.tryParse(_limit.text) ?? 10}',
                  });
                  if (context.mounted) showToast(context, 'Saved');
                },
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Cashiers need an admin PIN for voids, refunds, cash out, lowering a price, '
            'or any discount above this limit.',
            style: TextStyle(fontSize: 12, color: kMuted),
          ),
        ],
      ),
    );
  }
}

/// Who did what: voids, refunds, approvals, shift opening/closing.
class _AuditCard extends StatelessWidget {
  const _AuditCard();

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('MMM d, h:mm a');
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              'Activity log',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Text(
              'Voids, refunds, discounts, approvals, cash in/out and shifts. Latest first.',
              style: TextStyle(color: kMuted, fontSize: 12),
            ),
          ),
          const Divider(),
          SizedBox(
            height: 320,
            child: StreamBuilder<List<AuditLog>>(
              stream: db.watchAudit(),
              builder: (_, snap) {
                final rows = snap.data ?? const <AuditLog>[];
                if (rows.isEmpty) {
                  return const Center(
                    child: Text(
                      'Nothing yet.',
                      style: TextStyle(color: kMuted),
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (_, i) {
                    final a = rows[i];
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: kBorder)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 130,
                            child: Text(
                              fmt.format(a.at),
                              style: const TextStyle(color: kMuted),
                            ),
                          ),
                          SizedBox(width: 110, child: Text(a.byUser ?? '—')),
                          SizedBox(
                            width: 150,
                            child: Text(
                              a.action,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Expanded(child: Text(a.details ?? '')),
                        ],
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
