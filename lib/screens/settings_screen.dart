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
import '../services/esc_pos.dart';
import '../services/lan_sync.dart';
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
                    const SizedBox(height: 16),
                    const _LanSyncCard(),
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

  Widget _backupCard() => ValueListenableBuilder<BackupStatus>(
    valueListenable: Backups.status,
    builder: (_, status, _) => Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title(
            'Backups',
            'Automatic backups run while the POS is open. Overdue backups run when it opens again. The last ${Backups.keep} are kept.',
          ),
          InfoLabel(
            label: 'Automatic backup interval',
            child: ComboBox<int>(
              value: status.intervalHours,
              isExpanded: true,
              items: const [
                ComboBoxItem(value: 1, child: Text('Every hour')),
                ComboBoxItem(
                  value: 4,
                  child: Text('Every 4 hours (recommended)'),
                ),
                ComboBoxItem(value: 8, child: Text('Every 8 hours')),
                ComboBoxItem(value: 24, child: Text('Every 24 hours')),
              ],
              onChanged: status.isRunning
                  ? null
                  : (hours) async {
                      if (hours == null) return;
                      try {
                        await BackupScheduler.instance.setIntervalHours(hours);
                      } catch (e) {
                        if (mounted) {
                          showToast(
                            context,
                            'Could not change backup interval: $e',
                            severity: InfoBarSeverity.error,
                          );
                        }
                      }
                    },
            ),
          ),
          const SizedBox(height: 12),
          Text(
            status.isRunning
                ? 'Backup in progress…'
                : 'Last successful backup: ${status.lastSuccessAt == null ? 'None yet' : DateFormat('MMM d, yyyy · h:mm:ss a').format(status.lastSuccessAt!.toLocal())}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (status.lastSuccessPath != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: SelectableText(
                status.lastSuccessPath!,
                style: const TextStyle(fontSize: 12, color: kMuted),
              ),
            ),
          if (status.nextDue != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Next due: ${DateFormat('MMM d, yyyy · h:mm a').format(status.nextDue!.toLocal())}',
                style: const TextStyle(fontSize: 12, color: kMuted),
              ),
            ),
          if (status.nextDue == null)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'Next due: now, while the POS is open',
                style: TextStyle(fontSize: 12, color: kMuted),
              ),
            ),
          if (status.error.isNotEmpty) ...[
            const SizedBox(height: 8),
            InfoBar(
              title: Text(status.error),
              severity: InfoBarSeverity.warning,
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: status.isRunning
                    ? null
                    : () async {
                        try {
                          await Backups.create();
                          if (!mounted) return;
                          setState(() => _backups = Backups.list());
                          showToast(
                            context,
                            Backups.status.value.error.isEmpty
                                ? 'Backup created'
                                : Backups.status.value.error,
                            severity: Backups.status.value.error.isEmpty
                                ? InfoBarSeverity.success
                                : InfoBarSeverity.warning,
                          );
                        } catch (e) {
                          if (mounted) {
                            showToast(
                              context,
                              'Backup failed: $e',
                              severity: InfoBarSeverity.error,
                            );
                          }
                        }
                      },
                child: Text(status.isRunning ? 'Backing up…' : 'Back up now'),
              ),
              Button(
                child: const Text('Open backup folder'),
                onPressed: () async {
                  try {
                    await Process.run('explorer', [(await Backups.dir()).path]);
                  } catch (e) {
                    if (mounted) {
                      showToast(
                        context,
                        'Could not open backup folder: $e',
                        severity: InfoBarSeverity.error,
                      );
                    }
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Copy this folder to a USB drive or another safe location regularly.',
            style: TextStyle(color: kMuted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          FutureBuilder<List<File>>(
            // Refresh after automatic as well as manual backup completion.
            future: status.lastSuccessPath == null ? _backups : Backups.list(),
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
                          onPressed: status.isRunning
                              ? null
                              : () => _restore(f),
                          child: const Text('Restore'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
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
    try {
      await Backups.restore(f);
      exit(0);
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          'Restore failed: $e. If the database was closed, restart the POS.',
          severity: InfoBarSeverity.error,
        );
      }
    }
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
  late final _printerIp = TextEditingController(text: Session.printerIp);
  late final _printerPort = TextEditingController(
    text: '${Session.printerPort}',
  );
  late Future<List<Printer>> _printers = Printing.listPrinters();
  bool _testingPrinter = false;

  Future<void> _save(Map<String, String> v) async {
    await db.saveSettings(v);
    await Session.reload();
    if (mounted) setState(() {});
  }

  Future<void> _testEscPosPrint() async {
    final ip = _printerIp.text.trim();
    final port = int.tryParse(_printerPort.text.trim()) ?? 9100;
    if (ip.isEmpty) {
      showToast(
        context,
        'Enter a printer IP address first.',
        severity: InfoBarSeverity.warning,
      );
      return;
    }
    setState(() => _testingPrinter = true);
    final b = EscPosBuilder(columns: Session.printerColumns);
    b.init();
    b.alignCenter();
    b.setBold(true);
    b.textLine(Session.shopName);
    b.setBold(false);
    b.textLine('ESC/POS Thermal Printer Test');
    b.textLine(DateTime.now().toString().substring(0, 19));
    b.divider('=');
    b.textLine('Connection successful!');
    b.cut();

    final ok = await EscPosPrinter.printToNetwork(
      host: ip,
      port: port,
      bytes: b.bytes,
    );
    if (mounted) {
      setState(() => _testingPrinter = false);
      showToast(
        context,
        ok
            ? 'Test page sent to printer ($ip:$port).'
            : 'Failed to connect to printer at $ip:$port.',
        severity: ok ? InfoBarSeverity.success : InfoBarSeverity.error,
      );
    }
  }

  Future<void> _testKickDrawer() async {
    final ip = _printerIp.text.trim();
    final port = int.tryParse(_printerPort.text.trim()) ?? 9100;
    if (ip.isEmpty) {
      showToast(
        context,
        'Enter a printer IP address first.',
        severity: InfoBarSeverity.warning,
      );
      return;
    }
    final ok = await EscPosPrinter.kickCashDrawer(host: ip, port: port);
    if (mounted) {
      showToast(
        context,
        ok
            ? 'Cash drawer kick signal sent.'
            : 'Failed to reach printer at $ip:$port.',
        severity: ok ? InfoBarSeverity.success : InfoBarSeverity.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEscPos = Session.isEscPosPrinter;

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Point of Sale & Hardware',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const Text(
            'Receipt printer, cash drawer kick, and cashier discount limits.',
            style: TextStyle(color: kMuted, fontSize: 12),
          ),
          const SizedBox(height: 12),

          // Printer Output Type
          InfoLabel(
            label: 'Receipt Printer Connection',
            child: ComboBox<String>(
              value: Session.printerType,
              isExpanded: true,
              items: const [
                ComboBoxItem(
                  value: 'pdf',
                  child: Text('Windows Printer Driver (PDF Spooler)'),
                ),
                ComboBoxItem(
                  value: 'escpos',
                  child: Text(
                    'Direct ESC/POS Network/Thermal Printer (Fast / Zero Driver)',
                  ),
                ),
              ],
              onChanged: (v) => _save({'printerType': v ?? 'pdf'}),
            ),
          ),
          const SizedBox(height: 12),

          if (!isEscPos) ...[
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
                        label: 'Windows Printer',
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
            const SizedBox(height: 10),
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
          ] else ...[
            // ESC/POS Settings
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: InfoLabel(
                    label: 'Thermal Printer IP',
                    child: TextBox(
                      controller: _printerIp,
                      placeholder: 'e.g. 192.168.1.200',
                      onChanged: (v) => _save({'printerIp': v.trim()}),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: InfoLabel(
                    label: 'Port',
                    child: TextBox(
                      controller: _printerPort,
                      placeholder: '9100',
                      onChanged: (v) => _save({'printerPort': v.trim()}),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: InfoLabel(
                    label: 'Paper Width',
                    child: ComboBox<String>(
                      value: Session.printerWidth,
                      isExpanded: true,
                      items: const [
                        ComboBoxItem(
                          value: '80mm',
                          child: Text('80mm (48 col)'),
                        ),
                        ComboBoxItem(
                          value: '58mm',
                          child: Text('58mm (32 col)'),
                        ),
                      ],
                      onChanged: (v) => _save({'printerWidth': v ?? '80mm'}),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ToggleSwitch(
              checked: Session.autoPrintReceipt,
              content: const Text('Auto-print receipt immediately via ESC/POS'),
              onChanged: (v) => _save({'autoPrintReceipt': '$v'}),
            ),
            const SizedBox(height: 8),
            ToggleSwitch(
              checked: Session.kickDrawerOnSale,
              content: const Text('Kick cash drawer open on checkout'),
              onChanged: (v) => _save({'kickDrawerOnSale': '$v'}),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Button(
                  onPressed: _testingPrinter ? null : _testEscPosPrint,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(FluentIcons.print, size: 12),
                      const SizedBox(width: 6),
                      Text(_testingPrinter ? 'Connecting…' : 'Test Printer'),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Button(
                  onPressed: _testKickDrawer,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(FluentIcons.money, size: 12),
                      SizedBox(width: 6),
                      Text('Test Drawer Kick'),
                    ],
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 12),

          // Cashier limit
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
                child: const Text('Save limit'),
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
            'Discounts above this limit need an admin PIN.',
            style: TextStyle(fontSize: 12, color: kMuted),
          ),
        ],
      ),
    );
  }
}

/// Counter / Multi-Terminal Local Network (LAN) Sync Card.
class _LanSyncCard extends StatefulWidget {
  const _LanSyncCard();

  @override
  State<_LanSyncCard> createState() => _LanSyncCardState();
}

class _LanSyncCardState extends State<_LanSyncCard> {
  late final _hostIp = TextEditingController(text: Session.lanHostIp);
  late final _hostPort = TextEditingController(text: '${Session.lanHostPort}');
  late final _station = TextEditingController(text: Session.stationName);
  List<String> _localIps = [];
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _loadIps();
  }

  Future<void> _loadIps() async {
    final ips = await LanSyncService.getLocalIpAddresses();
    if (mounted) setState(() => _localIps = ips);
  }

  Future<void> _save(Map<String, String> v) async {
    await db.saveSettings(v);
    await Session.reload();
    if (mounted) setState(() {});
  }

  Future<void> _testConnection() async {
    setState(() => _testing = true);
    final client = LanClient(
      host: _hostIp.text.trim(),
      port: int.tryParse(_hostPort.text.trim()) ?? 8089,
    );
    final res = await client.ping();
    if (mounted) {
      setState(() => _testing = false);
      if (res != null) {
        showToast(
          context,
          'Connected to Host! (${res['shopName']} · ${res['station']})',
          severity: InfoBarSeverity.success,
        );
      } else {
        showToast(
          context,
          'Could not reach host at ${_hostIp.text}:${_hostPort.text}. Ensure host is running.',
          severity: InfoBarSeverity.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mode = Session.lanSyncMode;

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Multi-Terminal & LAN Sync',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const Text(
            'Connect multiple counters (Parts Desk, Bay) over the local Wi-Fi / Ethernet network.',
            style: TextStyle(color: kMuted, fontSize: 12),
          ),
          const SizedBox(height: 12),

          // Station Name
          InfoLabel(
            label: 'This Terminal Name',
            child: TextBox(
              controller: _station,
              placeholder: 'e.g. Main Cashier, Parts Counter, Bay 1',
              onChanged: (v) => _save({'stationName': v.trim()}),
            ),
          ),
          const SizedBox(height: 12),

          // Role Selection
          InfoLabel(
            label: 'Terminal Mode',
            child: ComboBox<String>(
              value: mode,
              isExpanded: true,
              items: const [
                ComboBoxItem(
                  value: 'standalone',
                  child: Text('Standalone (Single PC only)'),
                ),
                ComboBoxItem(
                  value: 'host',
                  child: Text('Primary Host Counter (Runs LAN station server)'),
                ),
                ComboBoxItem(
                  value: 'client',
                  child: Text('Secondary Terminal (Connects to Host Counter)'),
                ),
              ],
              onChanged: (v) async {
                final m = v ?? 'standalone';
                if (m == 'host') {
                  await LanSyncService.startServer(port: Session.lanHostPort);
                } else {
                  await LanSyncService.stopServer();
                }
                await _save({'lanSyncMode': m});
              },
            ),
          ),

          if (mode == 'host') ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFDCFCE7),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFF86EFAC)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        FluentIcons.server,
                        size: 14,
                        color: Color(0xFF15803D),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Host Server is Active',
                        style: TextStyle(
                          color: Color(0xFF15803D),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Connect secondary terminals to this host using IP: '
                    '${_localIps.isEmpty ? '127.0.0.1' : _localIps.join(' or ')} on Port ${Session.lanHostPort}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF166534),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (mode == 'client') ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: InfoLabel(
                    label: 'Primary Host IP Address',
                    child: TextBox(
                      controller: _hostIp,
                      placeholder: 'e.g. 192.168.1.105',
                      onChanged: (v) => _save({'lanHostIp': v.trim()}),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: InfoLabel(
                    label: 'Port',
                    child: TextBox(
                      controller: _hostPort,
                      placeholder: '8089',
                      onChanged: (v) => _save({'lanHostPort': v.trim()}),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Button(
              onPressed: _testing ? null : _testConnection,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(FluentIcons.plug_connected, size: 12),
                  const SizedBox(width: 6),
                  Text(_testing ? 'Connecting…' : 'Test Connection to Host'),
                ],
              ),
            ),
          ],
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
