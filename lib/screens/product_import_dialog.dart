import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:intl/intl.dart';

import '../services/product_import.dart';
import '../services/product_import_reader.dart';
import 'ui.dart';

final _importCurrency = NumberFormat.currency(symbol: '₱', decimalDigits: 2);

/// Mapping and review are local drafts. Only the final import button writes.
Future<int?> showProductImportDialog(
  BuildContext context, {
  required ProductImportFile file,
  required String filename,
  required ProductImporter importer,
}) => showDialog<int>(
  context: context,
  barrierDismissible: false,
  builder: (_) =>
      _ProductImportDialog(file: file, filename: filename, importer: importer),
);

class _ProductImportDialog extends StatefulWidget {
  const _ProductImportDialog({
    required this.file,
    required this.filename,
    required this.importer,
  });
  final ProductImportFile file;
  final String filename;
  final ProductImporter importer;

  @override
  State<_ProductImportDialog> createState() => _ProductImportDialogState();
}

class _ProductImportDialogState extends State<_ProductImportDialog> {
  int _sheetIndex = 0;
  int _header = 0;
  int _selected = 0;
  bool _review = false;
  bool _issuesOnly = false;
  List<SavedImportMapping> _savedMappings = [];
  String? _mappingName;
  final _mappingNameController = TextEditingController();
  bool _saving = false;
  bool _loading = true;
  String? _error;
  ImportCatalog? _catalog;
  Map<ImportField, int?> _mapping = {};
  List<ProductImportDraft> _drafts = [];
  final _controllers = <ImportField, TextEditingController>{};

  ProductImportSheet get _sheet => widget.file.sheets[_sheetIndex];
  List<String> get _headers => _sheet.rows.isEmpty ? [] : _sheet.rows[_header];
  ProductImportDraft get _current => _drafts[_selected];

  @override
  void initState() {
    super.initState();
    if (widget.file.sheets.isNotEmpty) _chooseSheet(0);
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    try {
      final catalog = await widget.importer.loadCatalog();
      final mappings = await widget.importer.loadMappings();
      if (!mounted) return;
      setState(() {
        _catalog = catalog;
        _savedMappings = mappings;
        _loading = false;
      });
    } catch (error) {
      if (mounted)
        setState(() {
          _loading = false;
          _error = 'Could not check inventory: $error';
        });
    }
  }

  void _chooseSheet(int index) {
    _sheetIndex = index;
    _header = _sheet.rows.isEmpty ? 0 : guessImportHeader(_sheet);
    _mapping = suggestImportMapping(_headers);
    _error = null;
    _mappingName = null;
  }

  void _setControllers() {
    for (final field in ImportField.values) {
      final controller = _controllers.putIfAbsent(
        field,
        TextEditingController.new,
      );
      controller.text = _current.value(field);
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _mappingNameController.dispose();
    super.dispose();
  }

  void _prepare() {
    try {
      final drafts = prepareProductImport(_sheet, _header, _mapping);
      setState(() {
        _drafts = drafts;
        _selected = 0;
        _review = true;
        _error = null;
        _setControllers();
      });
    } catch (error) {
      setState(
        () => _error = error is FormatException ? error.message : '$error',
      );
    }
  }

  Future<void> _saveMapping() async {
    try {
      await widget.importer.saveMapping(
        _mappingNameController.text,
        _headers,
        _mapping,
      );
      final mappings = await widget.importer.loadMappings();
      if (!mounted) return;
      setState(() {
        _savedMappings = mappings;
        _mappingName = _mappingNameController.text.trim();
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  void _markReviewed({bool next = false}) {
    setState(() {
      _current.markReviewed(_catalog!);
      if (next) {
        final order = [
          ...List.generate(
            _drafts.length - _selected - 1,
            (i) => _selected + i + 1,
          ),
          ...List.generate(_selected, (i) => i),
        ];
        for (final index in order) {
          if (_drafts[index].included && !_drafts[index].reviewed) {
            _selected = index;
            _setControllers();
            break;
          }
        }
      }
    });
  }

  Future<void> _back() async {
    if (_saving) return;
    final discard = await confirm(
      context,
      'Change column mapping?',
      'Returning to mapping discards your row edits and review marks. No products have been added.',
      action: 'Return to mapping',
    );
    if (discard && mounted && !_saving)
      setState(() {
        _review = false;
        _drafts = [];
        _error = null;
      });
  }

  Future<void> _save() async {
    if (_saving || _catalog == null) return;
    final included = _drafts.where((row) => row.included).toList();
    final issues = validateProductImport(_drafts, _catalog!);
    if (included.isEmpty ||
        included.any((row) => !row.reviewed || issues[row]!.isNotEmpty))
      return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final count = await widget.importer.commit(
        _drafts,
        filename: widget.filename,
      );
      if (!mounted) return;
      // Release the pop guard only after the database transaction has finished.
      setState(() => _saving = false);
      Navigator.of(context).pop(count);
    } catch (error) {
      ImportCatalog? fresh;
      try {
        fresh = await widget.importer.loadCatalog();
      } catch (_) {
        // Retain drafts and show the original import failure.
      }
      if (!mounted) return;
      setState(() {
        _catalog = fresh ?? _catalog;
        for (final draft in _drafts) {
          if (draft.action != ImportAction.create) draft.reviewed = false;
        }
        _saving = false;
        _error = 'Nothing was imported. $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final issues = _catalog == null
        ? <ProductImportDraft, List<String>>{}
        : validateProductImport(_drafts, _catalog!);
    final included = _drafts.where((row) => row.included).toList();
    final canSave =
        !_saving &&
        !_loading &&
        _catalog != null &&
        included.isNotEmpty &&
        included.every((row) => row.reviewed && issues[row]!.isEmpty);
    return PopScope(
      canPop: !_saving,
      child: ContentDialog(
        constraints: BoxConstraints(maxWidth: math.min(1020, size.width - 40)),
        title: Text(
          _review ? 'Review products before importing' : 'Import products',
        ),
        content: SizedBox(
          width: 972,
          height: math.min(530, math.max(280, size.height - 200)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${widget.filename}  ·  ${_review ? '2. Manual review' : '1. Map columns'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: kMuted),
              ),
              const SizedBox(height: 8),
              const Text(
                'Selling = cost +25% · Retail = cost +30%. File selling/retail prices are ignored.',
                style: TextStyle(fontSize: 12, color: kMuted),
              ),
              if (widget.file.warnings.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    widget.file.warnings.join('\n'),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF8D4E00),
                    ),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          _error!,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFB91C1C),
                            fontSize: 12,
                          ),
                        ),
                      ),
                      if (_catalog == null && !_loading)
                        Button(
                          onPressed: () {
                            setState(() {
                              _loading = true;
                              _error = null;
                            });
                            _loadCatalog();
                          },
                          child: const Text('Retry'),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Expanded(child: _review ? _reviewBody(issues) : _mappingBody()),
            ],
          ),
        ),
        actions: [
          if (_review)
            Button(
              onPressed: _saving ? null : _back,
              child: const Text('Back'),
            ),
          Button(
            key: const Key('import-cancel'),
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          if (!_review)
            FilledButton(
              key: const Key('import-prepare'),
              onPressed:
                  _loading ||
                      _catalog == null ||
                      widget.file.sheets.isEmpty ||
                      _sheet.rows.isEmpty
                  ? null
                  : _prepare,
              child: Text(_loading ? 'Checking inventory…' : 'Prepare review'),
            )
          else
            FilledButton(
              key: const Key('import-commit'),
              onPressed: canSave ? _save : null,
              child: Text(
                _saving
                    ? 'Importing…'
                    : 'Import reviewed products (${included.length})',
              ),
            ),
        ],
      ),
    );
  }

  Widget _mappingBody() {
    if (widget.file.sheets.isEmpty)
      return const Center(child: Text('This file has no product worksheets.'));
    return ListView(
      children: [
        Row(
          children: [
            Expanded(
              child: InfoLabel(
                label: 'Worksheet',
                child: ComboBox<int>(
                  value: _sheetIndex,
                  isExpanded: true,
                  items: [
                    for (var i = 0; i < widget.file.sheets.length; i++)
                      ComboBoxItem(
                        value: i,
                        child: Text(widget.file.sheets[i].name),
                      ),
                  ],
                  onChanged: (index) {
                    if (index != null) setState(() => _chooseSheet(index));
                  },
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: InfoLabel(
                label: 'Header row',
                child: ComboBox<int>(
                  value: _sheet.rows.isEmpty ? null : _header,
                  isExpanded: true,
                  items: [
                    for (var i = 0; i < _sheet.rows.length; i++)
                      ComboBoxItem(
                        value: i,
                        child: Text(
                          'Row ${i + 1}: ${_sheet.rows[i].take(3).join(' · ')}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (index) {
                    if (index != null)
                      setState(() {
                        _header = index;
                        _mapping = suggestImportMapping(_headers);
                        _mappingName = null;
                        _error = null;
                      });
                  },
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: InfoLabel(
                label: 'Saved mapping · matching headers only',
                child: ComboBox<String>(
                  key: const Key('import-saved-mapping'),
                  isExpanded: true,
                  value:
                      _savedMappings.any(
                        (m) => m.name == _mappingName && m.compatible(_headers),
                      )
                      ? _mappingName
                      : null,
                  placeholder: const Text('Choose a saved mapping'),
                  items: [
                    for (final mapping in _savedMappings.where(
                      (m) => m.compatible(_headers),
                    ))
                      ComboBoxItem(
                        value: mapping.name,
                        child: Text(mapping.name),
                      ),
                  ],
                  onChanged: (name) {
                    if (name == null) return;
                    final saved = _savedMappings.firstWhere(
                      (m) => m.name == name && m.compatible(_headers),
                    );
                    setState(() {
                      _mapping = Map.of(saved.mapping);
                      _mappingName = name;
                      _mappingNameController.text = name;
                      _error = null;
                    });
                  },
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: InfoLabel(
                label: 'Mapping name',
                child: TextBox(
                  key: const Key('import-mapping-name'),
                  controller: _mappingNameController,
                  placeholder: 'e.g. Monthly supplier parts',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Button(
              key: const Key('import-save-mapping'),
              onPressed: _saveMapping,
              child: const Text('Save mapping'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const Text(
          'Check the suggested matches. Unmapped fields can be filled in during review.',
          style: TextStyle(fontSize: 12, color: kMuted),
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < ImportField.values.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _mappingField(ImportField.values[i])),
                const SizedBox(width: 16),
                Expanded(
                  child: i + 1 < ImportField.values.length
                      ? _mappingField(ImportField.values[i + 1])
                      : const SizedBox(),
                ),
              ],
            ),
          ),
        const SizedBox(height: 6),
        const SectionLabel('Source preview · first 3 rows below header'),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _previewRow(_header + 1, _headers, header: true),
              for (
                var i = _header + 1;
                i < _sheet.rows.length && i <= _header + 3;
                i++
              )
                _previewRow(i + 1, _sheet.rows[i]),
            ],
          ),
        ),
      ],
    );
  }

  Widget _mappingField(ImportField field) => InfoLabel(
    label: field.label,
    child: ComboBox<int>(
      key: Key('map-${field.name}'),
      value: _mapping[field] ?? -1,
      isExpanded: true,
      items: [
        const ComboBoxItem(value: -1, child: Text('Not mapped')),
        for (var i = 0; i < _headers.length; i++)
          ComboBoxItem(
            value: i,
            child: Text(
              '${i + 1}. ${_headers[i].isEmpty ? '(empty header)' : _headers[i]}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (column) => setState(() {
        _mapping[field] = column == -1 ? null : column;
        _mappingName = null;
        _error = null;
      }),
    ),
  );

  Widget _previewRow(int number, List<String> row, {bool header = false}) =>
      Container(
        decoration: BoxDecoration(
          color: header ? kCanvas : null,
          border: const Border(bottom: BorderSide(color: kBorder)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 48,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text('$number', style: const TextStyle(color: kMuted)),
              ),
            ),
            for (var i = 0; i < _headers.length; i++)
              SizedBox(
                width: 160,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    i < row.length ? row[i] : '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: header ? FontWeight.w600 : FontWeight.normal,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _reviewBody(Map<ProductImportDraft, List<String>> issues) {
    final currentIssues = issues[_current] ?? [];
    final visibleIndices = [
      for (var i = 0; i < _drafts.length; i++)
        if (!_issuesOnly || (issues[_drafts[i]] ?? []).isNotEmpty) i,
    ];
    final target = _catalog == null ? null : importTarget(_current, _catalog!);
    final included = _drafts.where((row) => row.included).length;
    final reviewed = _drafts
        .where((row) => row.included && row.reviewed)
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '$included included · $reviewed reviewed · ${_drafts.length - included} excluded',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        const Text(
          'Check each included row and its action. Nothing is saved until the final import button.',
          style: TextStyle(fontSize: 12, color: kMuted),
        ),
        const SizedBox(height: 8),
        Checkbox(
          key: const Key('import-issues-only'),
          checked: _issuesOnly,
          onChanged: _saving
              ? null
              : (value) => setState(() => _issuesOnly = value ?? false),
          content: Text(
            'Issues only (${_drafts.where((d) => (issues[d] ?? []).isNotEmpty).length})',
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 260,
                child: Panel(
                  padding: EdgeInsets.zero,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: ListView.builder(
                      itemCount: visibleIndices.length,
                      itemBuilder: (_, visibleIndex) {
                        final index = visibleIndices[visibleIndex];
                        final draft = _drafts[index];
                        final rowIssues = issues[draft] ?? [];
                        return ListRow(
                          selected: index == _selected,
                          onTap: _saving
                              ? null
                              : () => setState(() {
                                  _selected = index;
                                  _setControllers();
                                }),
                          child: Row(
                            children: [
                              Checkbox(
                                key: Key('include-$index'),
                                checked: draft.included,
                                onChanged: _saving
                                    ? null
                                    : (value) => setState(() {
                                        draft.included = value ?? false;
                                        draft.reviewed = false;
                                      }),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      draft.value(ImportField.name).isEmpty
                                          ? 'Unnamed product'
                                          : draft.value(ImportField.name),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      'Row ${draft.sourceRow} · ${!draft.included
                                          ? 'Excluded'
                                          : rowIssues.isNotEmpty
                                          ? '${rowIssues.length} issues'
                                          : draft.reviewed
                                          ? 'Reviewed'
                                          : 'Needs review'}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color:
                                            draft.included &&
                                                rowIssues.isNotEmpty
                                            ? const Color(0xFFB91C1C)
                                            : kMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Panel(
                  padding: const EdgeInsets.all(14),
                  child: ListView(
                    key: ValueKey('import-detail-$_selected'),
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Source row ${_current.sourceRow}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          if (_current.reviewed)
                            const Pill('Reviewed', Tone.good),
                        ],
                      ),
                      const SizedBox(height: 10),
                      InfoLabel(
                        label:
                            'Import action · choose explicitly for existing products',
                        child: ComboBox<ImportAction>(
                          key: const Key('import-action'),
                          isExpanded: true,
                          value: _current.action,
                          items: [
                            for (final action in ImportAction.values)
                              ComboBoxItem(
                                value: action,
                                child: Text(action.label),
                              ),
                          ],
                          onChanged: _saving
                              ? null
                              : (action) {
                                  if (action != null)
                                    setState(() => _current.action = action);
                                },
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _current.action == ImportAction.create
                            ? 'Creates a new product with the opening stock shown below. Existing codes are blocked.'
                            : _current.action == ImportAction.update
                            ? 'Updates all details shown below, including cost and identifiers. Stock stays unchanged; opening stock is ignored.'
                            : 'Adds the quantity below to current stock and updates cost (and automatic prices). Other details stay unchanged.',
                        style: const TextStyle(fontSize: 12, color: kMuted),
                      ),
                      if (_current.action != ImportAction.create &&
                          target != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'Matched: ${target.name} · ${target.sku} · ${target.barcode} · Current stock ${target.quantity}',
                            key: const Key('import-matched-product'),
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      if (currentIssues.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final issue in currentIssues)
                                Text(
                                  '• $issue',
                                  style: const TextStyle(
                                    color: Color(0xFFB91C1C),
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      for (var i = 0; i < ImportField.values.length; i += 2)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: _editField(ImportField.values[i]),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: i + 1 < ImportField.values.length
                                    ? _editField(ImportField.values[i + 1])
                                    : const SizedBox(),
                              ),
                            ],
                          ),
                        ),
                      if (_current.value(ImportField.barcode).isEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Button(
                            key: const Key('import-use-sku'),
                            onPressed:
                                _saving ||
                                    _current.value(ImportField.sku).isEmpty
                                ? null
                                : () => setState(() {
                                    _current.edit(
                                      ImportField.barcode,
                                      _current.value(ImportField.sku),
                                    );
                                    _controllers[ImportField.barcode]!.text =
                                        _current.value(ImportField.barcode);
                                  }),
                            child: const Text('Use SKU as barcode'),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: kCanvas,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Automatic prices · read only',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Retail (+30%): ${_current.cost == null ? '—' : _importCurrency.format(_current.retailPrice)}',
                              key: const Key('import-retail'),
                            ),
                            Text(
                              'Selling (+25%): ${_current.cost == null ? '—' : _importCurrency.format(_current.sellingPrice)}',
                              key: const Key('import-selling'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        key: const Key('import-mark-reviewed'),
                        onPressed:
                            _saving ||
                                !_current.included ||
                                currentIssues.isNotEmpty ||
                                _current.reviewed
                            ? null
                            : () => _markReviewed(),
                        child: Text(
                          _current.reviewed
                              ? 'Row reviewed'
                              : 'Mark row reviewed',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Button(
                        key: const Key('import-review-next'),
                        onPressed:
                            _saving ||
                                !_current.included ||
                                currentIssues.isNotEmpty
                            ? null
                            : () => _markReviewed(next: true),
                        child: const Text('Review and next'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _editField(ImportField field) => InfoLabel(
    label:
        field == ImportField.quantity && _current.action != ImportAction.create
        ? (_current.action == ImportAction.update
              ? 'Quantity (ignored; stock unchanged)'
              : 'Quantity to add to stock')
        : field.label,
    child: TextBox(
      key: Key('edit-${field.name}'),
      controller: _controllers[field],
      enabled:
          !_saving &&
          !(field == ImportField.quantity &&
              _current.action == ImportAction.update),
      onChanged: (text) => setState(() => _current.edit(field, text)),
    ),
  );
}
