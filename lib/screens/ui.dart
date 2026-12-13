import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';

import '../data/database.dart';

/// Shared visual pieces so every screen looks the same.

const kBorder = Color(0xFFE0E1DD);
const kMuted = Color(0xFF686E69);
const kAccent = Color(0xFF161817);
const kInk = Color(0xFF161817);
const kCanvas = Color(0xFFEEEEEC);
const kSurface = Color(0xFFFFFFFF);

/// One shared, offline type and color system for the whole counter workspace.
FluentThemeData workshopTheme() => FluentThemeData(
  brightness: Brightness.light,
  fontFamily: 'Geist',
  accentColor: kAccent.toAccentColor(),
  activeColor: Colors.white,
  scaffoldBackgroundColor: kCanvas,
  cardColor: kSurface,
  visualDensity: VisualDensity.standard,
  typography: const Typography.raw(
    title: TextStyle(
      fontSize: 32,
      fontWeight: FontWeight.w600,
      letterSpacing: -1.2,
      color: kInk,
      height: 1.25,
    ),
    subtitle: TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.w600,
      color: kInk,
      height: 1.3,
    ),
    bodyLarge: TextStyle(fontSize: 18, color: kInk, height: 1.4),
    body: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w400,
      color: kInk,
      height: 1.4,
      fontFeatures: [FontFeature.tabularFigures()],
    ),
    bodyStrong: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: kInk,
      height: 1.4,
    ),
    caption: TextStyle(
      fontSize: 12,
      color: kMuted,
      fontWeight: FontWeight.w400,
      height: 1.4,
    ),
  ),
);

/// Scales the whole UI (text, controls, spacing, dialogs) by one factor.
///
/// In 'auto' mode the factor grows with the window width, so a big monitor
/// gets bigger text without the layout looking stretched.
class UiScaler extends StatelessWidget {
  const UiScaler({super.key, required this.mode, required this.child});
  final String mode;
  final Widget child;

  static double factorFor(String mode, double width, double height) {
    final fixed = double.tryParse(mode);
    if (fixed != null) return fixed.clamp(0.8, 2.0);
    // Grow with the window, but never so much that a 1280x760 layout no longer fits.
    final byWidth = width / 1280;
    final byHeight = height / 760;
    return (byWidth < byHeight ? byWidth : byHeight).clamp(1.0, 1.6);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final f = factorFor(mode, box.maxWidth, box.maxHeight);
        final size = Size(box.maxWidth / f, box.maxHeight / f);
        final mq = MediaQuery.of(context);
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: 0,
            minHeight: 0,
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: Transform.scale(
              scale: f,
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: MediaQuery(
                  data: mq.copyWith(
                    size: size,
                    padding: mq.padding / f,
                    viewInsets: mq.viewInsets / f,
                  ),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Product photo with a neutral placeholder when there is none (or the file is gone).
class ProductImage extends StatelessWidget {
  const ProductImage({
    super.key,
    required this.path,
    this.width,
    this.height,
    this.radius = 6,
  });
  final String? path;
  final double? width;
  final double? height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: width,
      height: height,
      color: const Color(0xFFF4F4F5),
      alignment: Alignment.center,
      child: Icon(
        FluentIcons.photo2,
        size: ((height ?? 40) * 0.35).clamp(12, 40),
        color: const Color(0xFFA1A1AA),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: path == null
          ? placeholder
          : Image.file(
              File(path!),
              width: width,
              height: height,
              fit: BoxFit.cover,
              // Decode at display size, not full camera resolution.
              cacheWidth: width == null ? null : (width! * 2).round(),
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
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
      StockStatus.ok => (
        'In stock',
        const Color(0xFF15803D),
        const Color(0xFFDCFCE7),
      ),
      StockStatus.low => (
        'Low',
        const Color(0xFFB45309),
        const Color(0xFFFEF3C7),
      ),
      StockStatus.out => (
        'Out',
        const Color(0xFFB91C1C),
        const Color(0xFFFEE2E2),
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class Pill extends StatelessWidget {
  const Pill(this.label, this.tone, {super.key});
  final String label;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (tone) {
      Tone.good => (const Color(0xFF15803D), const Color(0xFFDCFCE7)),
      Tone.warn => (const Color(0xFFB45309), const Color(0xFFFEF3C7)),
      Tone.bad => (const Color(0xFFB91C1C), const Color(0xFFFEE2E2)),
      Tone.info => (const Color(0xFF1D4ED8), const Color(0xFFDBEAFE)),
      Tone.neutral => (kMuted, const Color(0xFFF4F4F5)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}

enum Tone { good, warn, bad, info, neutral }

Pill invoiceStatusPill(String status, {bool overdue = false}) =>
    switch (status) {
      'paid' => const Pill('Paid', Tone.good),
      'partial' => Pill(
        overdue ? 'Partial · overdue' : 'Partial',
        overdue ? Tone.bad : Tone.warn,
      ),
      'void' => const Pill('Void', Tone.neutral),
      _ => Pill(overdue ? 'Overdue' : 'Unpaid', overdue ? Tone.bad : Tone.warn),
    };

Pill poStatusPill(String status) => switch (status) {
  'ordered' => const Pill('Ordered', Tone.info),
  'partially_received' => const Pill('Partly received', Tone.warn),
  'received' => const Pill('Received', Tone.good),
  'cancelled' => const Pill('Cancelled', Tone.neutral),
  _ => const Pill('Draft', Tone.neutral),
};

/// Page body with a list on the left and an optional detail panel on the right.
class MasterDetail extends StatelessWidget {
  const MasterDetail({
    super.key,
    required this.master,
    this.detail,
    this.detailWidth = 400,
  });
  final Widget master;
  final Widget? detail;
  final double detailWidth;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: master),
        if (detail != null) ...[
          const SizedBox(width: 16),
          SizedBox(width: detailWidth, child: detail),
        ],
      ],
    );
  }
}

/// A clickable list row inside a [Panel].
class ListRow extends StatelessWidget {
  const ListRow({
    super.key,
    required this.child,
    this.selected = false,
    this.onTap,
  });
  final Widget child;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return HoverButton(
      onPressed: onTap,
      builder: (context, states) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFFE7E8E4)
              : states.isHovered
              ? const Color(0xFFF4F4F5)
              : Colors.transparent,
          border: const Border(bottom: BorderSide(color: kBorder)),
        ),
        child: child,
      ),
    );
  }
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String message, {
  String action = 'Confirm',
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => ContentDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        Button(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: const TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.8,
      color: kMuted,
    ),
  );
}

void showToast(
  BuildContext context,
  String message, {
  InfoBarSeverity severity = InfoBarSeverity.success,
}) {
  displayInfoBar(
    context,
    builder: (context, close) =>
        InfoBar(title: Text(message), severity: severity, onClose: close),
  );
}
