import 'dart:convert';

import '../data/database.dart';

/// A frozen cart snapshot. Current product prices and stock are rechecked when
/// the UI rebuilds its lines with restoreHeld.
class SaleDraft {
  SaleDraft(this.data);
  final Map<String, dynamic> data;

  int? get customerId => data['customerId'] as int?;
  HeldSale get asHeldSale => HeldSale(
    id: -1,
    label: 'Recovered sale',
    data: jsonEncode(data),
    createdAt: DateTime.now(),
  );
}

/// Queued writes cannot let an older cart replace a newer snapshot. Flush the
/// queue before an atomic checkout/hold transfer, then write inside that same
/// database transaction and acknowledge only after the transaction commits.
class SaleDraftStore {
  SaleDraftStore(this.db, {required this.userId, required this.station});
  final AppDatabase db;
  final int userId;
  final String station;
  String get key => 'saleDraft.v1.$userId.${Uri.encodeComponent(station)}';
  Future<void> _tail = Future.value();
  String? _saved;
  Object? _error;

  SaleDraft? snapshot(
    List<CartLine> cart, {
    Customer? customer,
    double discount = 0,
  }) => cart.isEmpty
      ? null
      : SaleDraft({
          'version': 1,
          'userId': userId,
          'station': station,
          'customerId': customer?.id,
          'customer': customer?.name,
          'discount': discount,
          'lines': [
            for (final line in cart)
              {
                ...line.toJson(),
                'sku': line.product.sku,
                'barcode': line.product.barcode,
              },
          ],
        });

  String _encode(SaleDraft? draft) =>
      draft == null ? '' : jsonEncode(draft.data);

  Future<SaleDraft?> load() async {
    final raw = (await db.allSettings())[key] ?? '';
    if (raw.isEmpty) {
      _saved = '';
      return null;
    }
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> ||
        value['version'] != 1 ||
        value['userId'] != userId ||
        value['station'] != station ||
        value['lines'] is! List ||
        (value['lines'] as List).isEmpty ||
        (value['customer'] != null && value['customer'] is! String) ||
        (value['customerId'] != null && value['customerId'] is! int)) {
      throw const FormatException('Invalid unfinished sale');
    }
    final discount = value['discount'];
    if (discount is! num || !discount.isFinite || discount < 0) {
      throw const FormatException('Invalid saved discount');
    }
    for (final line in value['lines'] as List) {
      if (line is! Map ||
          line['productId'] is! int ||
          line['qty'] is! int ||
          (line['qty'] as int) <= 0 ||
          !['selling', 'retail'].contains(line['priceTier']) ||
          line['lineDiscount'] is! num ||
          !(line['lineDiscount'] as num).isFinite ||
          (line['lineDiscount'] as num) < 0) {
        throw const FormatException('Invalid saved item');
      }
    }
    _saved = raw;
    return SaleDraft(value);
  }

  void save(SaleDraft? draft) {
    final raw = _encode(draft);
    _tail = _tail.then((_) async {
      if (_saved == raw && _error == null) return;
      try {
        await db.saveSettings({key: raw});
        _saved = raw;
        _error = null;
      } catch (e) {
        _error = e;
      }
    });
  }

  Future<void> flush() async {
    await _tail;
    if (_error != null)
      throw StateError('Could not save unfinished sale: $_error');
  }

  Future<void> writeInTransaction(SaleDraft? draft) =>
      db.saveSettings({key: _encode(draft)});

  void acceptCommitted(SaleDraft? draft) {
    _saved = _encode(draft);
    _error = null;
  }
}
