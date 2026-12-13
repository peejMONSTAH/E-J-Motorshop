import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/services/product_import_reader.dart';

ProductImportFile csv(String value) => readProductImportFile(
  ImportReadRequest(
    bytes: Uint8List.fromList(utf8.encode(value)),
    filename: 'products.csv',
  ),
);

Uint8List workbook({
  String? rows,
  Map<String, String> extra = const {},
  List<String> names = const ['Products'],
  String styles = '',
  String shared = '',
}) {
  final parts = <String, String>{
    'xl/workbook.xml':
        '<workbook xmlns:r="urn:rels"><sheets>${[for (var i = 0; i < names.length; i++) '<sheet name="${names[i]}" r:id="r${i + 1}"/>'].join()}</sheets></workbook>',
    'xl/_rels/workbook.xml.rels':
        '<Relationships>${[for (var i = 0; i < names.length; i++) '<Relationship Id="r${i + 1}" Target="worksheets/sheet${i + 1}.xml"/>'].join()}</Relationships>',
    for (var i = 0; i < names.length; i++)
      'xl/worksheets/sheet${i + 1}.xml':
          '<worksheet><sheetData>${rows ?? '<row r="1"><c r="A1" t="inlineStr"><is><t>Product</t></is></c></row>'}</sheetData></worksheet>',
    if (styles.isNotEmpty) 'xl/styles.xml': styles,
    if (shared.isNotEmpty) 'xl/sharedStrings.xml': shared,
    ...extra,
  };
  final archive = Archive();
  for (final part in parts.entries) {
    final data = utf8.encode(part.value);
    archive.add(ArchiveFile(part.key, data.length, data));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

ProductImportFile xlsx(Uint8List bytes) => readProductImportFile(
  ImportReadRequest(bytes: bytes, filename: 'parts.xlsx'),
);

void main() {
  group('CSV import reader', () {
    test('finds delimiters after single-cell titles and blank lines', () {
      for (final delimiter in [';', '\t']) {
        final result = csv(
          'Stock report\n\nName${delimiter}SKU${delimiter}Cost\nOil${delimiter}001${delimiter}25\nBolt${delimiter}002${delimiter}8',
        );
        expect(result.sheets.single.rows, [
          ['Stock report'],
          [''],
          ['Name', 'SKU', 'Cost'],
          ['Oil', '001', '25'],
          ['Bolt', '002', '8'],
        ]);
      }
    });
    test('keeps quoted names, blank records and codes with leading zeros', () {
      final result = csv(
        '\uFEFFName,SKU,Cost\r\n"Oil, premium",00123,250.00\r\n\r\n"Bolt\nset",00009,5',
      );
      expect(result.sheets.single.rows, [
        ['Name', 'SKU', 'Cost'],
        ['Oil, premium', '00123', '250.00'],
        [''],
        ['Bolt\nset', '00009', '5'],
      ]);
    });
    test('detects semicolons and tabs outside quotes', () {
      expect(csv('Name;SKU;Cost\n"Oil, new";0001;4').sheets.single.rows.last, [
        'Oil, new',
        '0001',
        '4',
      ]);
      expect(csv('Name\tSKU\nOil\t0001').sheets.single.rows.last, [
        'Oil',
        '0001',
      ]);
    });
    test('reads UTF-16 BOMs and warns about Windows-1252', () {
      for (final endian in [Endian.little, Endian.big]) {
        const value = 'Name,SKU\nCafé,0001';
        final data = ByteData((value.length + 1) * 2)
          ..setUint16(0, 0xfeff, endian);
        for (var i = 0; i < value.length; i++) {
          data.setUint16((i + 1) * 2, value.codeUnitAt(i), endian);
        }
        final result = readProductImportFile(
          ImportReadRequest(
            bytes: data.buffer.asUint8List(),
            filename: 'parts.csv',
          ),
        );
        expect(result.sheets.single.rows.last, ['Café', '0001']);
      }
      final result = readProductImportFile(
        ImportReadRequest(
          bytes: Uint8List.fromList([78, 97, 109, 101, 10, 67, 97, 102, 233]),
          filename: 'parts.csv',
        ),
      );
      expect(result.sheets.single.rows.last.single, 'Café');
      expect(result.warnings.single, contains('Windows-1252'));
    });
    test('rejects malformed quoted values and unsupported old Excel', () {
      expect(() => csv('Name,SKU\n"unfinished,001'), throwsFormatException);
      expect(
        () => readProductImportFile(
          ImportReadRequest(bytes: Uint8List(0), filename: 'parts.xls'),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Save as .xlsx or CSV'),
          ),
        ),
      );
      expect(csv('  \n').sheets, isEmpty);
    });
    test('enforces row, column, file and cell limits', () {
      expect(
        () => csv(List.filled(2031, 'name').join('\n')),
        throwsFormatException,
      );
      expect(
        () => csv(List.filled(101, 'name').join(',')),
        throwsFormatException,
      );
      expect(
        () =>
            csv(List.filled(1001, List.filled(100, 'x').join(',')).join('\n')),
        throwsFormatException,
      );
      expect(
        () => readProductImportFile(
          ImportReadRequest(
            bytes: Uint8List(10 * 1024 * 1024 + 1),
            filename: 'parts.csv',
          ),
        ),
        throwsFormatException,
      );
    });
  });
  group('XLSX import reader', () {
    test('warns when Excel numeric codes may exceed reliable precision', () {
      final result = xlsx(
        workbook(
          rows:
              '<row r="1"><c r="A1"><v>1.234567890123456E+16</v></c><c r="B1" t="inlineStr"><is><t>001234567890123456</t></is></c></row>',
        ),
      );
      expect(result.warnings.single, contains('numeric precision'));
      expect(result.sheets.single.rows.single.last, '001234567890123456');
    });
    test(
      'reads shared and inline rich strings, sparse rows and formatted codes',
      () {
        final result = xlsx(
          workbook(
            rows:
                '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="inlineStr"><is><r><t>Product </t></r><r><t>name</t></r></is></c></row><row r="3"><c r="B3" s="1"><v>123.0</v></c><c r="D3"><v>45.0</v></c></row>',
            shared:
                '<sst><si><r><t>Stock </t></r><r><t>code</t></r></si></sst>',
            styles:
                '<styleSheet><numFmts><numFmt numFmtId="164" formatCode="000000"/></numFmts><cellXfs><xf numFmtId="0"/><xf numFmtId="164"/></cellXfs></styleSheet>',
          ),
        );
        expect(result.sheets.single.rows, [
          ['Stock code', 'Product name'],
          <String>[],
          ['', '000123', '', '45'],
        ]);
      },
    );
    test(
      'uses saved formula results, flags missing ones and preserves errors',
      () {
        final result = xlsx(
          workbook(
            rows:
                '<row r="1"><c r="A1"><f>2+3</f><v>5</v></c><c r="B1"><f>2+3</f></c><c r="C1" t="e"><v>#DIV/0!</v></c></row>',
          ),
        );
        expect(result.sheets.single.rows.single, ['5', '#FORMULA!', '#DIV/0!']);
        expect(result.warnings.single, contains('Only saved formula results'));
      },
    );
    test('retains workbook order and sheet names, ignores empty sheets', () {
      final result = xlsx(
        workbook(
          names: ['Parts', 'Accessories'],
          extra: {
            'xl/worksheets/sheet2.xml':
                '<worksheet><sheetData><row r="2"><c r="A2" t="inlineStr"><is><t>Helmet</t></is></c></row></sheetData></worksheet>',
          },
        ),
      );
      expect(result.sheets.map((s) => s.name), ['Parts', 'Accessories']);
      expect(result.sheets.last.rows, [
        <String>[],
        ['Helmet'],
      ]);
      expect(xlsx(workbook(rows: '')).sheets, isEmpty);
    });
    test('rejects damaged zip and broken shared references', () {
      expect(() => xlsx(Uint8List.fromList([1, 2, 3])), throwsFormatException);
      expect(
        () => xlsx(
          workbook(rows: '<row r="1"><c r="A1" t="s"><v>999</v></c></row>'),
        ),
        throwsFormatException,
      );
      expect(
        () => xlsx(workbook(extra: {'xl/workbook.xml': '<broken'})),
        throwsFormatException,
      );
    });
    test('rejects oversized sparse ranges, sheet count and total cells', () {
      expect(
        () => xlsx(
          workbook(rows: '<row r="2031"><c r="A2031"><v>1</v></c></row>'),
        ),
        throwsFormatException,
      );
      expect(
        () => xlsx(workbook(rows: '<row r="1"><c r="CW1"><v>1</v></c></row>')),
        throwsFormatException,
      );
      expect(
        () => xlsx(workbook(names: List.generate(21, (i) => 'Sheet$i'))),
        throwsFormatException,
      );
      final rows = [
        for (var r = 1; r <= 1001; r++)
          '<row r="$r"><c r="CV$r"><v>1</v></c></row>',
      ].join();
      expect(() => xlsx(workbook(rows: rows)), throwsFormatException);
    });
    test('rejects excessive expanded ZIP size before inflating', () {
      final bytes = workbook();
      final data = ByteData.sublistView(bytes);
      for (var i = 0; i <= bytes.length - 46; i++) {
        if (data.getUint32(i, Endian.little) == 0x02014b50) {
          data.setUint32(i + 24, 61 * 1024 * 1024, Endian.little);
          break;
        }
      }
      expect(
        () => xlsx(bytes),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('60 MB'),
          ),
        ),
      );
    });
  });
}
