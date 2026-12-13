import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:xml/xml.dart';

class ProductImportFile {
  final List<ProductImportSheet> sheets;
  final List<String> warnings;
  const ProductImportFile({required this.sheets, this.warnings = const []});
}

class ProductImportSheet {
  final String name;
  final List<List<String>> rows;
  const ProductImportSheet({required this.name, required this.rows});
}

class ImportReadRequest {
  final Uint8List bytes;
  final String filename;
  const ImportReadRequest({required this.bytes, required this.filename});
}

const _maxRows = 2030;
const _maxColumns = 100;
const _maxCells = 100000;
const _maxExpanded = 60 * 1024 * 1024;

/// Pure parsing only: safe to run with compute; never opens or changes a file.
ProductImportFile readProductImportFile(ImportReadRequest request) {
  if (request.bytes.length > 10 * 1024 * 1024) {
    throw const FormatException('The import file must be 10 MB or smaller.');
  }
  final extension = request.filename.toLowerCase().split('.').last;
  if (extension == 'xls') {
    throw const FormatException(
      'Old .xls files are unsupported. Save as .xlsx or CSV.',
    );
  }
  if (extension != 'xlsx' && extension != 'csv') {
    throw const FormatException('Choose an .xlsx or CSV file.');
  }
  try {
    return extension == 'xlsx' ? _xlsx(request.bytes) : _csv(request.bytes);
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException(
      'The file is damaged or is not a valid spreadsheet. Save a new .xlsx or CSV copy.',
    );
  }
}

ProductImportFile _csv(Uint8List bytes) {
  final warnings = <String>[];
  String text;
  if (bytes.length >= 2 &&
      ((bytes[0] == 255 && bytes[1] == 254) ||
          (bytes[0] == 254 && bytes[1] == 255))) {
    if (bytes.length.isOdd)
      throw const FormatException('The UTF-16 CSV file is truncated.');
    final data = ByteData.sublistView(bytes);
    final endian = bytes[0] == 255 ? Endian.little : Endian.big;
    text = String.fromCharCodes([
      for (var i = 2; i < bytes.length; i += 2) data.getUint16(i, endian),
    ]);
  } else {
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      // Windows exports frequently use CP1252 rather than UTF-8.
      const extras = [
        0x20ac,
        0x81,
        0x201a,
        0x192,
        0x201e,
        0x2026,
        0x2020,
        0x2021,
        0x2c6,
        0x2030,
        0x160,
        0x2039,
        0x152,
        0x8d,
        0x17d,
        0x8f,
        0x90,
        0x2018,
        0x2019,
        0x201c,
        0x201d,
        0x2022,
        0x2013,
        0x2014,
        0x2dc,
        0x2122,
        0x161,
        0x203a,
        0x153,
        0x9d,
        0x17e,
        0x178,
      ];
      text = String.fromCharCodes(
        bytes.map((b) => b >= 128 && b <= 159 ? extras[b - 128] : b),
      );
      warnings.add(
        'Read this CSV using Windows-1252 encoding. Check names and special characters before importing.',
      );
    }
  }
  text = text
      .replaceFirst(RegExp('^\uFEFF'), '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  if (text.trim().isEmpty)
    return ProductImportFile(sheets: const [], warnings: warnings);
  // Compare repeated column counts across records. A report title or blank
  // lines before the header must not decide the delimiter.
  final frequencies = <String, Map<int, int>>{',': {}, ';': {}, '\t': {}};
  final counts = {',': 0, ';': 0, '\t': 0};
  var quoted = false;
  var records = 0;
  void record() {
    for (final delimiter in counts.keys) {
      final count = counts[delimiter]!;
      if (count > 0) {
        final frequency = frequencies[delimiter]!;
        frequency[count] = (frequency[count] ?? 0) + 1;
      }
      counts[delimiter] = 0;
    }
    records++;
  }

  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (char == '"') {
      if (quoted && i + 1 < text.length && text[i + 1] == '"') {
        i++;
        continue;
      }
      quoted = !quoted;
    } else if (!quoted) {
      if (char == '\n') {
        record();
        if (records >= 30) break;
        continue;
      }
      if (counts.containsKey(char)) counts[char] = counts[char]! + 1;
    }
  }
  if (records < 30) record();
  int score(String delimiter) {
    var best = 0;
    for (final entry in frequencies[delimiter]!.entries) {
      // Consistency first; prefer the wider table if consistency ties.
      final candidate = entry.value * 1000 + entry.key;
      if (candidate > best) best = candidate;
    }
    return best;
  }

  final delimiter = counts.keys.reduce((a, b) => score(a) >= score(b) ? a : b);
  final decoded = CsvToListConverter(
    fieldDelimiter: delimiter,
    eol: '\n',
    shouldParseNumbers: false,
    allowInvalid: false,
  ).convert(text);
  var cells = 0;
  final rows = <List<String>>[];
  for (final row in decoded) {
    cells += row.length;
    _checkBounds(rows.length + 1, row.length, cells);
    rows.add(row.map((value) => value?.toString() ?? '').toList());
  }
  return ProductImportFile(
    sheets: [ProductImportSheet(name: 'CSV', rows: rows)],
    warnings: warnings,
  );
}

void _checkBounds(int row, int column, int cells) {
  if (row > _maxRows)
    throw const FormatException(
      'A worksheet exceeds 2,030 rows. Split it into smaller files.',
    );
  if (column > _maxColumns)
    throw const FormatException(
      'A worksheet exceeds 100 columns. Remove unused columns.',
    );
  if (cells > _maxCells)
    throw const FormatException(
      'The workbook exceeds 100,000 cells. Split it into smaller files.',
    );
}

/// Check ZIP directory sizes before inflating anything (including unused parts).
void _checkZip(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  int u16(int p) => data.getUint16(p, Endian.little);
  int u32(int p) => data.getUint32(p, Endian.little);
  var end = -1;
  for (var p = bytes.length - 22; p >= 0 && p >= bytes.length - 65557; p--) {
    if (u32(p) == 0x06054b50 && p + 22 + u16(p + 20) == bytes.length) {
      end = p;
      break;
    }
  }
  if (end < 0)
    throw const FormatException('This is not a valid .xlsx ZIP workbook.');
  final entries = u16(end + 10);
  if (u16(end + 4) != 0 ||
      u16(end + 6) != 0 ||
      entries > 4096 ||
      u16(end + 8) != entries) {
    throw const FormatException(
      'This workbook ZIP structure is unsupported or too large.',
    );
  }
  var p = u32(end + 16);
  final directoryEnd = p + u32(end + 12);
  if (directoryEnd > end)
    throw const FormatException('The workbook ZIP directory is damaged.');
  var expanded = 0;
  for (var i = 0; i < entries; i++) {
    if (p + 46 > directoryEnd || u32(p) != 0x02014b50)
      throw const FormatException('The workbook ZIP directory is damaged.');
    expanded += u32(p + 24);
    if (expanded > _maxExpanded)
      throw const FormatException('The expanded workbook exceeds 60 MB.');
    if (u16(p + 8) & 1 != 0)
      throw const FormatException(
        'Password-protected workbooks are unsupported. Save an unprotected copy.',
      );
    p += 46 + u16(p + 28) + u16(p + 30) + u16(p + 32);
    if (p > directoryEnd)
      throw const FormatException('The workbook ZIP directory is damaged.');
  }
}

Iterable<XmlElement> _elements(XmlNode node, String name) =>
    node.descendants.whereType<XmlElement>().where((e) => e.name.local == name);
String _allText(XmlNode node) =>
    _elements(node, 't').map((e) => e.innerText).join();
String? _attribute(XmlElement node, String name) {
  for (final a in node.attributes) {
    if (a.name.local == name) return a.value;
  }
  return null;
}

ProductImportFile _xlsx(Uint8List bytes) {
  _checkZip(bytes);
  final archive = ZipDecoder().decodeBytes(bytes, verify: true);
  XmlDocument? xml(String name, {bool required = false}) {
    final file = archive.find(name);
    if (file == null) {
      if (required) throw FormatException('The workbook is missing $name.');
      return null;
    }
    final content = file.readBytes();
    if (content == null || content.length > _maxExpanded)
      throw const FormatException('The workbook contains an invalid part.');
    return XmlDocument.parse(utf8.decode(content));
  }

  final workbook = xml('xl/workbook.xml', required: true)!;
  final relationships = xml('xl/_rels/workbook.xml.rels', required: true)!;
  final targets = <String, String>{};
  for (final rel in _elements(relationships, 'Relationship')) {
    if (rel.getAttribute('TargetMode') == 'External') continue;
    final id = rel.getAttribute('Id');
    final target = rel.getAttribute('Target');
    if (id == null || target == null) continue;
    final uri = Uri.parse('xl/workbook.xml').resolve(target);
    if (uri.hasScheme || uri.hasAuthority || uri.path.startsWith('../'))
      continue;
    targets[id] = uri.path.replaceFirst(RegExp('^/'), '');
  }
  final sharedXml = xml('xl/sharedStrings.xml');
  final shared = sharedXml == null
      ? <String>[]
      : _elements(sharedXml, 'si').map(_allText).toList();
  final styles = xml('xl/styles.xml');
  final formats = <int, String>{};
  final styleFormats = <int>[];
  if (styles != null) {
    for (final format in _elements(styles, 'numFmt')) {
      final id = int.tryParse(format.getAttribute('numFmtId') ?? '');
      if (id != null) formats[id] = format.getAttribute('formatCode') ?? '';
    }
    final xfs = _elements(styles, 'cellXfs').firstOrNull;
    if (xfs != null) {
      for (final xf in xfs.childElements.where((e) => e.name.local == 'xf')) {
        styleFormats.add(int.tryParse(xf.getAttribute('numFmtId') ?? '') ?? 0);
      }
    }
  }
  final sheetNodes = _elements(workbook, 'sheet').toList();
  if (sheetNodes.length > 20)
    throw const FormatException('The workbook exceeds 20 worksheets.');
  var totalCells = 0;
  var formulaFound = false;
  var longNumericFound = false;
  final sheets = <ProductImportSheet>[];
  for (final sheet in sheetNodes) {
    final target = targets[_attribute(sheet, 'id')];
    if (target == null)
      throw const FormatException(
        'A worksheet reference is missing or external.',
      );
    final document = xml(target, required: true)!;
    final rows = <List<String>>[];
    var lastRow = 0;
    for (final row in _elements(document, 'row')) {
      final r = int.tryParse(row.getAttribute('r') ?? '') ?? lastRow + 1;
      if (r < 1 || r <= lastRow)
        throw const FormatException('A worksheet has invalid row references.');
      _checkBounds(r, 0, totalCells);
      while (rows.length < r) {
        rows.add(<String>[]);
      }
      final values = rows[r - 1];
      var lastColumn = 0;
      for (final cell in row.childElements.where((e) => e.name.local == 'c')) {
        final ref = cell.getAttribute('r');
        var column = lastColumn + 1;
        if (ref != null) {
          final match = RegExp(r'^([A-Za-z]+)([0-9]+)$').firstMatch(ref);
          if (match == null || int.tryParse(match.group(2)!) != r)
            throw const FormatException(
              'A worksheet has invalid cell references.',
            );
          column = 0;
          for (final letter in match.group(1)!.toUpperCase().codeUnits) {
            column = column * 26 + letter - 64;
          }
        }
        if (column <= lastColumn)
          throw const FormatException(
            'A worksheet has duplicate or unordered cells.',
          );
        totalCells += column - values.length;
        _checkBounds(r, column, totalCells);
        while (values.length < column) {
          values.add('');
        }
        final type = cell.getAttribute('t');
        final valueNode = cell.childElements
            .where((e) => e.name.local == 'v')
            .firstOrNull;
        final formula = cell.childElements.any((e) => e.name.local == 'f');
        if (formula) formulaFound = true;
        var value = valueNode?.innerText ?? '';
        if (formula && valueNode == null) {
          value = '#FORMULA!';
        } else if (type == 's') {
          final index = int.tryParse(value);
          if (index == null || index < 0 || index >= shared.length)
            throw const FormatException(
              'A workbook text reference is damaged.',
            );
          value = shared[index];
        } else if (type == 'inlineStr') {
          value = _allText(cell);
        } else if (type != 'str' && type != 'e' && type != 'b') {
          final numeric = double.tryParse(value);
          if (numeric != null && numeric.isFinite) {
            final digits = value
                .split(RegExp('[eE]'))
                .first
                .replaceAll(RegExp('[^0-9]'), '')
                .replaceFirst(RegExp('^0+'), '');
            if (numeric.abs() >= 1e15 || digits.length > 15) {
              longNumericFound = true;
            }
          }
          final style = int.tryParse(cell.getAttribute('s') ?? '') ?? -1;
          final format = style >= 0 && style < styleFormats.length
              ? formats[styleFormats[style]]
              : null;
          value = _number(value, format);
        }
        values[column - 1] = value;
        lastColumn = column;
      }
      lastRow = r;
    }
    if (rows.any((r) => r.any((v) => v.isNotEmpty))) {
      sheets.add(
        ProductImportSheet(
          name: sheet.getAttribute('name') ?? 'Sheet ${sheets.length + 1}',
          rows: rows,
        ),
      );
    }
  }
  return ProductImportFile(
    sheets: sheets,
    warnings: [
      if (formulaFound)
        'This workbook contains formulas. Only saved formula results are read; check them against Excel. Cells without saved results show #FORMULA! and must be corrected.',
      if (longNumericFound)
        'Excel limits numeric precision. Long numeric codes may already be rounded; check them and store SKU/barcode cells as Text in Excel.',
    ],
  );
}

String _number(String raw, String? format) {
  if (raw.isEmpty) return raw;
  // A plain integer format is commonly used for fixed-width SKU/barcode codes.
  final integer = BigInt.tryParse(raw.replaceFirst(RegExp(r'\.0+$'), ''));
  if (integer != null) {
    final plain = integer.toString();
    if (format != null &&
        RegExp(r'^0{2,}$').hasMatch(format) &&
        integer >= BigInt.zero)
      return plain.padLeft(format.length, '0');
    return plain;
  }
  final n = double.tryParse(raw);
  if (n == null || !n.isFinite) return raw;
  // Convert scientific notation for ordinary inventory quantities and prices.
  if (n.abs() < 1e15 && n == n.truncateToDouble()) {
    final plain = n.toInt().toString();
    if (format != null && RegExp(r'^0{2,}$').hasMatch(format) && n >= 0) {
      return plain.padLeft(format.length, '0');
    }
    return plain;
  }
  return raw;
}
