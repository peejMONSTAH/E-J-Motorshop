import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import '../data/database.dart';
import 'product_import_reader.dart';
import 'session.dart';

enum ImportField {
  name('Product name', [
    'name',
    'product',
    'product name',
    'item',
    'item name',
    'description',
    'item description',
  ]),
  sku('SKU', [
    'sku',
    'item code',
    'product code',
    'part number',
    'part no',
    'stock code',
    'code',
  ]),
  barcode('Barcode', ['barcode', 'bar code', 'ean', 'upc', 'gtin']),
  cost('Cost price', [
    'cost',
    'cost price',
    'unit cost',
    'purchase price',
    'buying price',
    'buy price',
    'original cost',
  ]),
  quantity('Opening stock', [
    'quantity',
    'qty',
    'stock',
    'on hand',
    'stock on hand',
    'opening stock',
    'quantity on hand',
    'available stock',
  ]),
  brand('Brand', ['brand', 'manufacturer', 'make']),
  fits('Fits models', [
    'fits',
    'fits models',
    'compatibility',
    'compatible models',
    'model',
    'models',
  ]),
  category('Category', ['category', 'product category', 'type']),
  unit('Unit', ['unit', 'uom', 'unit of measure']),
  reorder('Reorder level', [
    'reorder',
    'reorder level',
    'reorder at',
    'minimum stock',
    'min stock',
    'reorder point',
  ]),
  location('Location', ['location', 'shelf', 'bin', 'storage location']),
  supplier('Supplier', ['supplier', 'supplier name', 'vendor', 'vendor name']);

  const ImportField(this.label, this.aliases);
  final String label;
  final List<String> aliases;
}

String _normalized(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

Map<ImportField, int?> suggestImportMapping(List<String> headers) {
  final used = <int>{};
  return {
    for (final field in ImportField.values)
      field: () {
        for (final alias in field.aliases) {
          final matches = <int>[
            for (var i = 0; i < headers.length; i++)
              if (!used.contains(i) &&
                  _normalized(headers[i]) == _normalized(alias))
                i,
          ];
          if (matches.length == 1) {
            used.add(matches.single);
            return matches.single;
          }
        }
        return null;
      }(),
  };
}

int guessImportHeader(ProductImportSheet sheet) {
  var bestRow = 0;
  var bestScore = -1;
  for (var i = 0; i < sheet.rows.length && i < 30; i++) {
    final mapping = suggestImportMapping(sheet.rows[i]);
    final score = mapping.entries.fold<int>(
      0,
      (sum, e) =>
          sum +
          (e.value == null
              ? 0
              : e.key == ImportField.name || e.key == ImportField.cost
              ? 3
              : 1),
    );
    if (score > bestScore) {
      bestScore = score;
      bestRow = i;
    }
  }
  return bestRow;
}

enum ImportAction {
  create('Create new product'),
  update('Update details only'),
  restock('Restock existing product');

  const ImportAction(this.label);
  final String label;
}

class SavedImportMapping {
  const SavedImportMapping(this.name, this.headers, this.mapping);
  final String name;
  final List<String> headers;
  final Map<ImportField, int?> mapping;
  bool compatible(List<String> source) =>
      jsonEncode(headers) == jsonEncode(source.map(_normalized).toList());
}

Product? importTarget(ProductImportDraft draft, ImportCatalog catalog) {
  final matches = catalog.products
      .where(
        (p) =>
            p.sku.toLowerCase() == draft.value(ImportField.sku).toLowerCase() ||
            p.barcode.toLowerCase() ==
                draft.value(ImportField.barcode).toLowerCase(),
      )
      .toList();
  return matches.length == 1 ? matches.single : null;
}

class ProductImportDraft {
  ProductImportDraft({
    required this.sourceRow,
    required this.values,
    this.included = true,
    this.reviewed = false,
  });
  final int sourceRow;
  final Map<ImportField, String> values;
  bool included;
  bool reviewed;
  ImportAction _action = ImportAction.create;
  String? _reviewedTarget;
  ImportAction get action => _action;
  set action(ImportAction value) {
    _action = value;
    reviewed = false;
    _reviewedTarget = null;
  }

  void markReviewed(ImportCatalog catalog) {
    final target = importTarget(this, catalog);
    _reviewedTarget = target == null ? null : jsonEncode(target.toJson());
    reviewed = true;
  }

  String value(ImportField field) => values[field]?.trim() ?? '';
  void edit(ImportField field, String text) {
    values[field] = text;
    reviewed = false;
  }

  double? get cost => parseImportCost(value(ImportField.cost));
  double get sellingPrice => money((cost ?? 0) * 1.25);
  double get retailPrice => money((cost ?? 0) * 1.30);
}

List<ProductImportDraft> prepareProductImport(
  ProductImportSheet sheet,
  int headerRow,
  Map<ImportField, int?> mapping,
) {
  if (headerRow < 0 || headerRow >= sheet.rows.length)
    throw const FormatException('Choose a header row.');
  final columns = mapping.values.whereType<int>().toList();
  if (columns.toSet().length != columns.length)
    throw const FormatException(
      'A source column can only map to one product field.',
    );
  final result = <ProductImportDraft>[];
  for (var i = headerRow + 1; i < sheet.rows.length; i++) {
    final row = sheet.rows[i];
    if (row.every((cell) => cell.trim().isEmpty)) continue;
    final values = <ImportField, String>{};
    for (final field in ImportField.values) {
      final col = mapping[field];
      values[field] = col != null && col >= 0 && col < row.length
          ? row[col].trim()
          : '';
    }
    if (values[ImportField.unit]!.isEmpty) values[ImportField.unit] = 'pc';
    if (values[ImportField.quantity]!.isEmpty)
      values[ImportField.quantity] = '0';
    if (values[ImportField.reorder]!.isEmpty) values[ImportField.reorder] = '5';
    result.add(ProductImportDraft(sourceRow: i + 1, values: values));
  }
  if (result.isEmpty)
    throw const FormatException(
      'No product rows were found below this header.',
    );
  if (result.length > 2000)
    throw const FormatException('Import at most 2,000 products at a time.');
  return result;
}

double? parseImportCost(String text) {
  var value = text.trim().replaceAll(
    RegExp(r'PHP|₱|\s', caseSensitive: false),
    '',
  );
  if (value.contains(',')) {
    if (!RegExp(r'^\d{1,3}(,\d{3})+(\.\d+)?$').hasMatch(value)) return null;
    value = value.replaceAll(',', '');
  }
  if (!RegExp(r'^\d+(\.\d+)?$').hasMatch(value)) return null;
  final parsed = double.tryParse(value);
  return parsed != null && parsed.isFinite && parsed <= 1e12 ? parsed : null;
}

int? parseImportCount(String text) {
  if (!RegExp(r'^\d+(\.0+)?$').hasMatch(text.trim())) return null;
  final n = double.tryParse(text.trim());
  return n != null && n.isFinite && n <= 2147483647 ? n.toInt() : null;
}

class ImportCatalog {
  const ImportCatalog({required this.products, required this.suppliers});
  final List<Product> products;
  final List<Supplier> suppliers;
}

Map<ProductImportDraft, List<String>> validateProductImport(
  List<ProductImportDraft> drafts,
  ImportCatalog catalog,
) {
  final included = drafts.where((d) => d.included).toList();
  final existingSkus = catalog.products.map((p) => p.sku.toLowerCase()).toSet();
  final existingBarcodes = catalog.products
      .map((p) => p.barcode.toLowerCase())
      .toSet();
  final bySku = <String, List<Product>>{};
  final byBarcode = <String, List<Product>>{};
  for (final product in catalog.products) {
    (bySku[product.sku.toLowerCase()] ??= []).add(product);
    (byBarcode[product.barcode.toLowerCase()] ??= []).add(product);
  }
  final targets = <ProductImportDraft, Product?>{};
  final targetCounts = <int, int>{};
  for (final draft in drafts) {
    final matches = <int, Product>{
      for (final product
          in bySku[draft.value(ImportField.sku).toLowerCase()] ?? <Product>[])
        product.id: product,
      for (final product
          in byBarcode[draft.value(ImportField.barcode).toLowerCase()] ??
              <Product>[])
        product.id: product,
    };
    final target = matches.length == 1 ? matches.values.single : null;
    targets[draft] = target;
    if (draft.included &&
        draft.action != ImportAction.create &&
        target != null) {
      targetCounts.update(target.id, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final skuCounts = <String, int>{};
  final barcodeCounts = <String, int>{};
  for (final draft in included) {
    final sku = draft.value(ImportField.sku).toLowerCase();
    final barcode = draft.value(ImportField.barcode).toLowerCase();
    skuCounts.update(sku, (n) => n + 1, ifAbsent: () => 1);
    barcodeCounts.update(barcode, (n) => n + 1, ifAbsent: () => 1);
  }
  return {
    for (final draft in drafts)
      draft: () {
        final issues = <String>[];
        for (final field in [
          ImportField.name,
          ImportField.sku,
          ImportField.barcode,
        ]) {
          if (draft.value(field).isEmpty)
            issues.add('${field.label} is required.');
        }
        for (final field in ImportField.values) {
          if (RegExp(
            r'^#(REF!|VALUE!|DIV/0!|N/A|NAME\?|NUM!|NULL!|FORMULA!)$',
          ).hasMatch(draft.value(field))) {
            issues.add(
              '${field.label} contains an Excel error or an uncached formula. Replace it with a value.',
            );
          }
          if (draft.value(field).length > 1000)
            issues.add(
              '${field.label} is too long (maximum 1,000 characters).',
            );
        }
        if (draft.cost == null)
          issues.add('Enter a valid nonnegative cost price, such as 1250.50.');
        if (draft.action != ImportAction.update &&
            parseImportCount(draft.value(ImportField.quantity)) == null)
          issues.add('Opening stock must be a nonnegative whole number.');
        if (parseImportCount(draft.value(ImportField.reorder)) == null)
          issues.add('Reorder level must be a nonnegative whole number.');
        final sku = draft.value(ImportField.sku).toLowerCase();
        final barcode = draft.value(ImportField.barcode).toLowerCase();
        if (draft.action == ImportAction.create &&
            sku.isNotEmpty &&
            existingSkus.contains(sku))
          issues.add(
            'SKU already exists in inventory (including archived products).',
          );
        if (draft.action == ImportAction.create &&
            barcode.isNotEmpty &&
            existingBarcodes.contains(barcode))
          issues.add(
            'Barcode already exists in inventory (including archived products).',
          );
        if (draft.action != ImportAction.create) {
          final target = targets[draft];
          if (target == null) {
            issues.add(
              'SKU and barcode must identify one existing product; conflicting matches cannot be imported.',
            );
          } else {
            if (!target.active)
              issues.add(
                'The matched product is archived. Restore it before importing.',
              );
            if ((targetCounts[target.id] ?? 0) > 1) {
              issues.add(
                'Multiple included rows target the same existing product.',
              );
            }
            if (draft.action == ImportAction.restock) {
              final quantity = parseImportCount(
                draft.value(ImportField.quantity),
              );
              if (quantity == null || quantity <= 0)
                issues.add('Restock quantity must be a positive whole number.');
              if (quantity != null && target.quantity + quantity > 2147483647)
                issues.add('Resulting stock quantity is too large.');
            }
          }
        }
        if (draft.included && sku.isNotEmpty && skuCounts[sku]! > 1)
          issues.add('SKU is repeated in the included rows.');
        if (draft.included && barcode.isNotEmpty && barcodeCounts[barcode]! > 1)
          issues.add('Barcode is repeated in the included rows.');
        final supplier = draft.value(ImportField.supplier);
        if (supplier.isNotEmpty) {
          final count = catalog.suppliers
              .where(
                (s) => s.name.trim().toLowerCase() == supplier.toLowerCase(),
              )
              .length;
          if (count != 1)
            issues.add(
              count == 0
                  ? 'Supplier is not registered. Create it first or clear this field.'
                  : 'Supplier name matches multiple suppliers. Clear this field and assign it later.',
            );
        }
        return issues;
      }(),
  };
}

class ProductImporter {
  ProductImporter(this.database);
  final AppDatabase database;

  Future<ImportCatalog> loadCatalog() async => ImportCatalog(
    products: await database.select(database.products).get(),
    suppliers: await database.select(database.suppliers).get(),
  );

  Future<List<SavedImportMapping>> loadMappings() async {
    final result = <SavedImportMapping>[];
    for (final entry in (await database.allSettings()).entries) {
      if (!entry.key.startsWith('importMapping.')) continue;
      try {
        final data = jsonDecode(entry.value) as Map<String, dynamic>;
        final headers = List<String>.from(data['headers'] as List);
        final columns = data['mapping'] as Map<String, dynamic>;
        final mapping = <ImportField, int?>{
          for (final field in ImportField.values)
            field: columns[field.name] as int?,
        };
        final indices = mapping.values.whereType<int>().toList();
        if (indices.any((i) => i < 0 || i >= headers.length) ||
            indices.toSet().length != indices.length)
          continue;
        result.add(
          SavedImportMapping(data['name'] as String, headers, mapping),
        );
      } catch (_) {
        /* Ignore invalid saved settings; source data stays untouched. */
      }
    }
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  Future<void> saveMapping(
    String name,
    List<String> headers,
    Map<ImportField, int?> mapping,
  ) async {
    if (!Session.isAdmin)
      throw StateError('Only an administrator can save import mappings.');
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 80)
      throw const FormatException('Enter a mapping name of 1–80 characters.');
    final indices = mapping.values.whereType<int>().toList();
    if (indices.any((i) => i < 0 || i >= headers.length) ||
        indices.toSet().length != indices.length)
      throw const FormatException(
        'Choose distinct valid source columns before saving.',
      );
    await database.saveSettings({
      'importMapping.${Uri.encodeComponent(trimmed.toLowerCase())}': jsonEncode(
        {
          'name': trimmed,
          'headers': headers.map(_normalized).toList(),
          'mapping': {
            for (final field in ImportField.values) field.name: mapping[field],
          },
        },
      ),
    });
  }

  /// Product reading, mapping and review never change inventory. This final step
  /// creates or changes products; one invalid or conflicting row rolls the whole batch back.
  Future<int> commit(
    List<ProductImportDraft> drafts, {
    required String filename,
  }) async {
    if (!Session.isAdmin)
      throw StateError('Only an administrator can import products.');
    return database.transaction(() async {
      final selected = drafts.where((d) => d.included).toList();
      if (selected.isEmpty) throw StateError('Include at least one product.');
      final catalog = await loadCatalog();
      final issues = validateProductImport(drafts, catalog);
      for (final draft in selected) {
        if (!draft.reviewed)
          throw StateError('Review row ${draft.sourceRow} before importing.');
        if (draft.action != ImportAction.create &&
            draft._reviewedTarget !=
                jsonEncode(importTarget(draft, catalog)?.toJson())) {
          draft.reviewed = false;
          throw StateError(
            'Inventory changed for row ${draft.sourceRow}. Check it and mark it reviewed again.',
          );
        }
        if (issues[draft]!.isNotEmpty)
          throw StateError('Row ${draft.sourceRow}: ${issues[draft]!.first}');
      }
      final categories = {
        for (final c in await database.select(database.categories).get())
          c.name.trim().toLowerCase(): c.id,
      };
      for (final draft in selected) {
        String? optional(ImportField f) =>
            draft.value(f).isEmpty ? null : draft.value(f);
        final category = optional(ImportField.category);
        int? categoryId;
        if (category != null && draft.action != ImportAction.restock) {
          categoryId =
              categories[category.toLowerCase()] ??
              await database.ensureCategory(category);
          categories[category.toLowerCase()] = categoryId;
        }
        final supplier = optional(ImportField.supplier);
        final companion = ProductsCompanion.insert(
          name: draft.value(ImportField.name),
          sku: draft.value(ImportField.sku),
          barcode: draft.value(ImportField.barcode),
          costPrice: Value(draft.cost!),
          sellPrice: Value(draft.sellingPrice),
          unit: Value(
            draft.value(ImportField.unit).isEmpty
                ? 'pc'
                : draft.value(ImportField.unit),
          ),
          brand: Value(optional(ImportField.brand)),
          compatibility: Value(optional(ImportField.fits)),
          location: Value(optional(ImportField.location)),
          categoryId: Value(categoryId),
          supplierId: Value(
            supplier == null
                ? null
                : catalog.suppliers
                      .singleWhere(
                        (s) =>
                            s.name.trim().toLowerCase() ==
                            supplier.toLowerCase(),
                      )
                      .id,
          ),
          reorderLevel: Value(
            parseImportCount(draft.value(ImportField.reorder))!,
          ),
        );
        final target = importTarget(draft, catalog);
        final int id;
        if (draft.action == ImportAction.create) {
          id = await database.into(database.products).insert(companion);
        } else {
          id = target!.id;
          if (draft.action == ImportAction.update) {
            await (database.update(
              database.products,
            )..where((p) => p.id.equals(id))).write(companion);
          }
        }
        final qty = draft.action == ImportAction.update
            ? 0
            : parseImportCount(draft.value(ImportField.quantity))!;
        if (qty > 0 && draft.action != ImportAction.update)
          await database.moveStock(
            id,
            'in',
            qty,
            unitCost: draft.cost,
            note: 'Product import: $filename, row ${draft.sourceRow}',
          );
        await database.audit(
          Session.user?.name,
          'Product import: ${draft.action.name}',
          '$filename, row ${draft.sourceRow}; product $id; quantity ${draft.action == ImportAction.update ? 'unchanged' : '+$qty'}',
        );
      }
      return selected.length;
    });
  }
}
