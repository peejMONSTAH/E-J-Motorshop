import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Global hardware barcode scanner detector for USB HID scanners.
///
/// Barcode scanners act as USB keyboards sending rapid bursts of keystrokes
/// (< 45ms between characters) terminated by an Enter key.
/// This handler catches barcode scans globally across the application,
/// allowing scanning to work even if an input box does not currently have focus.
class BarcodeScannerService {
  BarcodeScannerService({
    this.maxInterKeyMs = 45,
    this.minBarcodeLength = 3,
  });

  final int maxInterKeyMs;
  final int minBarcodeLength;

  final StringBuffer _buffer = StringBuffer();
  DateTime _lastTime = DateTime.fromMillisecondsSinceEpoch(0);
  int _charCountInBurst = 0;

  void Function(String barcode)? onBarcodeScanned;

  bool handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) {
      return false;
    }

    final now = DateTime.now();
    final elapsed = now.difference(_lastTime).inMilliseconds;
    _lastTime = now;

    // Check for Enter key (terminates barcode scan)
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (_charCountInBurst >= minBarcodeLength) {
        final code = _buffer.toString().trim();
        _buffer.clear();
        _charCountInBurst = 0;
        if (code.isNotEmpty && onBarcodeScanned != null) {
          onBarcodeScanned!(code);
          return true; // Intercept enter so it doesn't trigger active buttons
        }
      }
      _buffer.clear();
      _charCountInBurst = 0;
      return false;
    }

    final char = event.character;
    if (char == null || char.isEmpty) {
      return false;
    }

    // If typing gap was too slow, reset burst tracking
    if (elapsed > maxInterKeyMs && _charCountInBurst > 0) {
      _buffer.clear();
      _charCountInBurst = 0;
    }

    _buffer.write(char);
    _charCountInBurst++;

    return false;
  }
}

/// A widget wrapper that registers global hardware scanner bursts while mounted.
class BarcodeScannerScope extends StatefulWidget {
  const BarcodeScannerScope({
    super.key,
    required this.child,
    required this.onScan,
    this.enabled = true,
  });

  final Widget child;
  final void Function(String barcode) onScan;
  final bool enabled;

  @override
  State<BarcodeScannerScope> createState() => _BarcodeScannerScopeState();
}

class _BarcodeScannerScopeState extends State<BarcodeScannerScope> {
  late final BarcodeScannerService _scanner = BarcodeScannerService();

  @override
  void initState() {
    super.initState();
    _scanner.onBarcodeScanned = (code) {
      if (widget.enabled && mounted) {
        widget.onScan(code);
      }
    };
    HardwareKeyboard.instance.addHandler(_scanner.handleKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_scanner.handleKeyEvent);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
