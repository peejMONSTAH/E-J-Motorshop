import 'package:fluent_ui/fluent_ui.dart';

import '../data/database.dart';

/// Shared visual pieces so every screen looks the same.

const kBorder = Color(0xFFE4E4E7);
const kMuted = Color(0xFF71717A);

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: kBorder),
      ),
      child: child,
    );
  }
}

enum StockStatus { ok, low, out }

StockStatus statusOf(Product p) => p.quantity <= 0
    ? StockStatus.out
    : p.quantity <= p.reorderLevel
        ? StockStatus.low
        : StockStatus.ok;

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.status, {super.key});
  final StockStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, fg, bg) = switch (status) {
      StockStatus.ok => ('In stock', const Color(0xFF15803D), const Color(0xFFDCFCE7)),
      StockStatus.low => ('Low', const Color(0xFFB45309), const Color(0xFFFEF3C7)),
      StockStatus.out => ('Out', const Color(0xFFB91C1C), const Color(0xFFFEE2E2)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Text(label, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(text.toUpperCase(),
      style: const TextStyle(
          fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: kMuted));
}

void showToast(BuildContext context, String message,
    {InfoBarSeverity severity = InfoBarSeverity.success}) {
  displayInfoBar(context,
      builder: (context, close) =>
          InfoBar(title: Text(message), severity: severity, onClose: close));
}
