import 'dart:convert';
import 'dart:io';

import '../data/database.dart';
import '../main.dart';
import 'session.dart';

/// Local Network (LAN) Multi-Counter Sync Service.
/// Allows a primary cashier PC to host a local station server, and other counters
/// (parts desk, service bay) to connect, sync products, and park carts remotely.
class LanSyncService {
  static HttpServer? _server;
  static bool get isRunning => _server != null;

  /// Returns non-loopback local IPv4 addresses (e.g. 192.168.1.X) for setup in settings.
  static Future<List<String>> getLocalIpAddresses() async {
    final ips = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) {
            ips.add(addr.address);
          }
        }
      }
    } catch (_) {}
    return ips;
  }

  /// Starts the embedded LAN sync server on the primary register host.
  static Future<bool> startServer({int port = 8089}) async {
    if (_server != null) return true;
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
      _server!.listen(_handleRequest);
      return true;
    } catch (e) {
      _server = null;
      return false;
    }
  }

  /// Stops the embedded server.
  static Future<void> stopServer() async {
    await _server?.close(force: true);
    _server = null;
  }

  static Future<void> _handleRequest(HttpRequest request) async {
    final res = request.response;
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    res.headers.set('Access-Control-Allow-Headers', 'Content-Type');

    if (request.method == 'OPTIONS') {
      res.statusCode = HttpStatus.ok;
      await res.close();
      return;
    }

    final path = request.uri.path;

    try {
      if (path == '/api/info' && request.method == 'GET') {
        final payload = {
          'shopName': Session.shopName,
          'station': Session.stationName,
          'status': 'online',
          'serverTime': DateTime.now().toIso8601String(),
        };
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(payload));
      } else if (path == '/api/products' && request.method == 'GET') {
        final products = await db.allProducts();
        final payload = [
          for (final p in products)
            {
              'id': p.id,
              'sku': p.sku,
              'barcode': p.barcode,
              'name': p.name,
              'brand': p.brand,
              'unit': p.unit,
              'costPrice': p.costPrice,
              'sellPrice': p.sellPrice,
              'retailPrice': p.retailPrice,
              'quantity': p.quantity,
              'reorderLevel': p.reorderLevel,
              'compatibility': p.compatibility,
            }
        ];
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(payload));
      } else if (path == '/api/held' && request.method == 'GET') {
        final held = await db.select(db.heldSales).get();
        final payload = [
          for (final h in held)
            {
              'id': h.id,
              'label': h.label,
              'data': h.data,
              'cashier': h.cashier,
              'createdAt': h.createdAt.toIso8601String(),
            }
        ];
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(payload));
      } else if (path == '/api/held' && request.method == 'POST') {
        final body = await utf8.decoder.bind(request).join();
        final json = jsonDecode(body) as Map<String, dynamic>;
        final label = json['label'] as String? ?? 'Remote Terminal Cart';
        final data = json['data'] as String;
        final cashier = json['cashier'] as String? ?? Session.stationName;

        final id = await db.holdSaleRaw(label, data, cashier: cashier);
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'success': true, 'id': id}));
      } else {
        res.statusCode = HttpStatus.notFound;
        res.write(jsonEncode({'error': 'Not found'}));
      }
    } catch (e) {
      res.statusCode = HttpStatus.internalServerError;
      res.write(jsonEncode({'error': '$e'}));
    } finally {
      await res.close();
    }
  }
}

/// Client helper used by secondary terminals to connect to the host counter.
class LanClient {
  LanClient({required this.host, this.port = 8089});

  final String host;
  final int port;

  Uri _uri(String path) => Uri(scheme: 'http', host: host, port: port, path: path);

  /// Pings the Host server and returns station info if reachable.
  Future<Map<String, dynamic>?> ping({Duration timeout = const Duration(seconds: 3)}) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(_uri('/api/info')).timeout(timeout);
      final res = await req.close().timeout(timeout);
      if (res.statusCode == HttpStatus.ok) {
        final body = await utf8.decoder.bind(res).join();
        return jsonDecode(body) as Map<String, dynamic>;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Parks a cart on the primary Host counter from this terminal.
  Future<bool> parkCartOnHost({
    required String label,
    required String cartDataJson,
    String? cashier,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.postUrl(_uri('/api/held')).timeout(timeout);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'label': label,
        'data': cartDataJson,
        'cashier': cashier ?? Session.stationName,
      }));
      final res = await req.close().timeout(timeout);
      return res.statusCode == HttpStatus.ok;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }
}
