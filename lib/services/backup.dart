import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../main.dart';

/// Backups live in Documents\Motorshop Backups as plain SQLite files.
class Backups {
  static const keep = 30;

  static Future<Directory> dir() async {
    final d = Directory(
      p.join(
        (await getApplicationDocumentsDirectory()).path,
        'Motorshop Backups',
      ),
    );
    await d.create(recursive: true);
    return d;
  }

  static Future<File> liveDbFile() async => File(
    p.join((await getApplicationDocumentsDirectory()).path, 'motorshop.sqlite'),
  );

  static Future<List<File>> list() async {
    final files =
        (await dir())
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.sqlite'))
            .toList()
          ..sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  static Future<File> create({String tag = 'manual'}) async {
    final name =
        'motorshop_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}_$tag.sqlite';
    final file = File(p.join((await dir()).path, name));
    await db.backupTo(file.path);
    await _prune();
    return file;
  }

  /// One automatic backup per day, made at startup.
  static Future<void> autoDaily() async {
    final today = DateFormat('yyyyMMdd').format(DateTime.now());
    final existing = await list();
    if (existing.any((f) => p.basename(f.path).startsWith('motorshop_$today')))
      return;
    await create(tag: 'auto');
  }

  static Future<void> _prune() async {
    final files = await list();
    for (final f in files.skip(keep)) {
      await f.delete();
    }
  }

  /// Replaces the live database with [backup]. The app must exit afterwards.
  static Future<void> restore(File backup) async {
    await create(tag: 'before-restore');
    await db.close();
    final live = await liveDbFile();
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final f = File('${live.path}$suffix');
      if (await f.exists()) await f.delete();
    }
    await backup.copy(live.path);
  }
}
