import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Product photos are copied into Documents\Motorshop Images so they survive
/// the original file being moved or deleted.
class ProductImages {
  static const _types = XTypeGroup(
    label: 'Images',
    extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp'],
  );

  static Future<Directory> dir() async {
    final d = Directory(
      p.join(
        (await getApplicationDocumentsDirectory()).path,
        'Motorshop Images',
      ),
    );
    await d.create(recursive: true);
    return d;
  }

  /// Opens a file picker; returns the stored copy's path, or null if cancelled.
  static Future<String?> pick() async {
    final file = await openFile(acceptedTypeGroups: [_types]);
    if (file == null) return null;
    final ext = p.extension(file.path).toLowerCase();
    final dest = p.join(
      (await dir()).path,
      'img_${DateTime.now().millisecondsSinceEpoch}$ext',
    );
    await File(file.path).copy(dest);
    return dest;
  }
}
