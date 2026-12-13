import 'dart:async';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import '../data/database.dart';
import '../main.dart';
import '../screens/login_screen.dart';
import '../screens/ui.dart';
import '../screens/shop_logo.dart';
import 'backup.dart';
import 'session.dart';
import 'branding.dart';

class AlreadyRunning implements Exception {}

/// Appends to Documents\Motorshop Logs\motorshop.log. Never throws.
Future<void> logError(String where, Object error, [StackTrace? stack]) async {
  try {
    final dir = Directory(
      p.join((await getApplicationDocumentsDirectory()).path, 'Motorshop Logs'),
    );
    await dir.create(recursive: true);
    await File(p.join(dir.path, 'motorshop.log')).writeAsString(
      '[${DateTime.now()}] $where: $error\n${stack ?? ''}\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {}
}

Future<String> logPath() async => p.join(
  (await getApplicationDocumentsDirectory()).path,
  'Motorshop Logs',
  'motorshop.log',
);

/// True if another motorshop.exe (besides this one) is running.
Future<bool> _otherInstanceRunning() async {
  try {
    final r = await Process.run('tasklist', [
      '/FI',
      'IMAGENAME eq motorshop.exe',
      '/NH',
      '/FO',
      'CSV',
    ]).timeout(const Duration(seconds: 3));
    final count = '${r.stdout}'
        .toLowerCase()
        .split('\n')
        .where((l) => l.contains('"motorshop.exe"'))
        .length;
    return count > 1;
  } catch (_) {
    return false;
  }
}

/// Shows a "Starting…" screen, opens the database, then hands over to sign-in.
/// Any failure is shown on screen (and logged) instead of leaving a blank window.
class StartupGate extends StatefulWidget {
  const StartupGate({super.key});

  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate> {
  late Future<void> _ready = _init();
  bool _dbOpened = false;

  Future<void> _init() async {
    if (await _otherInstanceRunning()) throw AlreadyRunning();
    if (_dbOpened) {
      await BackupScheduler.instance.stop();
      await db.close();
    }
    await Backups.recoverInterruptedRestore();
    db = AppDatabase();
    _dbOpened = true;
    await Session.reload().timeout(
      const Duration(seconds: 20),
      onTimeout: () => throw TimeoutException(
        'The database did not open within 20 seconds. It may be locked by another program or a sync tool.',
      ),
    );
    // The backup must never hold up the counter; run it in the background.
    unawaited(
      BackupScheduler.instance
          .start(db)
          .catchError(
            (Object e, StackTrace s) => logError('backup scheduler', e, s),
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _ready,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return ScaffoldPage(
            content: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ShopLogo(size: 112),
                  const SizedBox(height: 20),
                  const ProgressRing(),
                  const SizedBox(height: 16),
                  const Text(
                    'Starting ${ShopBrand.name}…',
                    style: TextStyle(color: kMuted),
                  ),
                ],
              ),
            ),
          );
        }
        if (snap.hasError) {
          if (snap.error is! AlreadyRunning)
            logError('startup', snap.error!, snap.stackTrace);
          return _StartupError(
            error: snap.error!,
            onRetry: () => setState(() => _ready = _init()),
          );
        }
        return const LoginScreen();
      },
    );
  }
}

class _StartupError extends StatelessWidget {
  const _StartupError({required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final running = error is AlreadyRunning;
    return ScaffoldPage(
      content: Center(
        child: SizedBox(
          width: 520,
          child: Panel(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  running
                      ? 'Motorshop is already open'
                      : 'Motorshop could not start',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  running
                      ? 'Another Motorshop window is already running (check the taskbar). '
                            'Only one can be open at a time because they share the same data.'
                      : 'Something went wrong while opening the shop data. Your data has not been changed. '
                            'Try again, or restart the PC. If it keeps happening, send the log file to whoever maintains this app.',
                ),
                if (!running) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF4F4F5),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: SelectableText(
                      '$error',
                      style: const TextStyle(
                        fontSize: 12,
                        fontFamily: 'Consolas',
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (running)
                      FilledButton(
                        child: const Text('Close this window'),
                        onPressed: () => windowManager.close(),
                      )
                    else ...[
                      FilledButton(
                        onPressed: onRetry,
                        child: const Text('Try again'),
                      ),
                      Button(
                        child: const Text('Open log file'),
                        onPressed: () async =>
                            Process.run('notepad', [await logPath()]),
                      ),
                      Button(
                        child: const Text('Open backup folder'),
                        onPressed: () async => Process.run('explorer', [
                          (await Backups.dir()).path,
                        ]),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
