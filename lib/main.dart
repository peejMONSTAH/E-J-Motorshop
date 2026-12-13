import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/material.dart' as m;
import 'package:flutter/foundation.dart'
    show LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter/services.dart' show rootBundle, MissingPluginException;
import 'package:window_manager/window_manager.dart';

import 'data/database.dart';
import 'screens/dashboard_screen.dart';
import 'screens/invoices_screen.dart';
import 'screens/login_screen.dart';
import 'screens/pos_screen.dart';
import 'screens/products_screen.dart';
import 'screens/reports_screen.dart';
import 'screens/sales_history_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/suppliers_screen.dart';
import 'screens/ui.dart';
import 'screens/shop_logo.dart';
import 'screens/screen_motion.dart';
import 'services/session.dart';
import 'services/branding.dart';
import 'services/startup.dart';
import 'services/backup.dart';

/// Opened by [StartupGate] (not here) so a slow or broken database shows an error, not a blank window.
late AppDatabase db;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Geist',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  FlutterError.onError = (d) {
    FlutterError.presentError(d);
    logError('flutter', d.exception, d.stack);
  };
  PlatformDispatcher.instance.onError = (e, s) {
    logError('uncaught', e, s);
    return true;
  };

  await windowManager.ensureInitialized();
  // Mount and rasterize the startup UI before changing the native surface.
  // Showing/maximizing before runApp races the runner's first-frame display.
  runApp(const MotorshopApp());
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      title: ShopBrand.name,
      minimumSize: Size(1100, 700),
      backgroundColor: kCanvas,
    ),
  );
  // Keep these awaited: the plugin's optional callback is a VoidCallback and
  // does not await asynchronous work inside it.
  await windowManager.show();
  await windowManager.maximize();
  await windowManager.focus();
  WidgetsBinding.instance.scheduleForcedFrame();
}

class MotorshopApp extends StatelessWidget {
  const MotorshopApp({super.key});

  @override
  Widget build(BuildContext context) {
    return FluentApp(
      title: ShopBrand.name,
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.light,
      localizationsDelegates: const [
        FluentLocalizations.delegate,
        m.DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      theme: workshopTheme(),
      // Wraps the navigator, so pages, dialogs and popups all scale together.
      builder: (context, child) => ValueListenableBuilder<String>(
        valueListenable: Session.uiScale,
        builder: (_, mode, _) => UiScaler(mode: mode, child: child!),
      ),
      home: const StartupGate(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WindowListener {
  int _index = 0;
  final Map<int, Widget> _opened = {};
  final _posKey = GlobalKey<PosScreenState>();
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    unawaited(_guardClose(true));
  }

  Future<void> _guardClose(bool enabled) async {
    try {
      await windowManager.setPreventClose(enabled);
    } on MissingPluginException {
      // Widget tests do not host the native window-manager plugin.
    } catch (error, stack) {
      await logError('window close guard', error, stack);
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    unawaited(_guardClose(false));
    super.dispose();
  }

  @override
  void onWindowClose() => unawaited(_closeWindow());

  Future<void> _closeWindow() async {
    if (_leaving) return;
    _leaving = true;
    try {
      final canLeave =
          await _posKey.currentState?.confirmLeave('close') ?? true;
      if (!canLeave || !mounted) return;
      await BackupScheduler.instance.stop();
      await _guardClose(false);
      await windowManager.close();
    } catch (error, stack) {
      await _guardClose(true);
      if (mounted) {
        await BackupScheduler.instance.start(db);
        showToast(
          context,
          'Could not close safely. Please try again.',
          severity: InfoBarSeverity.error,
        );
      }
      await logError('close window', error, stack);
    } finally {
      _leaving = false;
    }
  }

  void _select(int index) => setState(() => _index = index);

  Future<void> _logout() async {
    if (_leaving) return;
    _leaving = true;
    try {
      final canLeave =
          await _posKey.currentState?.confirmLeave('sign out') ?? true;
      if (!canLeave || !mounted) return;
      Session.user = null;
      Navigator.of(
        context,
      ).pushReplacement(FluentPageRoute(builder: (_) => const LoginScreen()));
    } finally {
      _leaving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final admin = Session.isAdmin;
    final labels = [
      'Dashboard',
      'Stock',
      'Point of Sale',
      'Sales History',
      'Invoices',
      if (admin) 'Suppliers',
      if (admin) 'Reports',
    ];
    final pages = <Widget Function()>[
      () => DashboardScreen(
        onOpenStock: () => _select(1),
        onOpenSalesHistory: () => _select(3),
      ),
      () => const ProductsScreen(),
      () => PosScreen(key: _posKey),
      () => const SalesHistoryScreen(),
      () => const InvoicesScreen(),
      if (admin) () => const SuppliersScreen(),
      if (admin) () => const ReportsScreen(),
      if (admin) () => const SettingsScreen(),
    ];
    _opened.putIfAbsent(_index, pages[_index]);
    final brand = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const ShopLogo(size: 48),
        const SizedBox(width: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                Session.shopName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.5,
                ),
              ),
              const SizedBox(height: 2),
              const Text(
                'Sales & inventory',
                style: TextStyle(fontSize: 12, color: kMuted),
              ),
            ],
          ),
        ),
      ],
    );
    final navigation = SlidingNavigation(
      labels: labels,
      selected: _index,
      onSelected: _select,
    );
    final account = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: const BoxDecoration(
            color: Color(0xFF26735A),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 110),
          child: Text(
            Session.user?.name ?? '',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
        ),
        const SizedBox(width: 10),
        Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFFDDDFDA),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: Text(
            admin ? 'A' : 'C',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
    Widget railButton(IconData icon, String tooltip, VoidCallback onPressed) =>
        Tooltip(
          message: tooltip,
          child: IconButton(
            icon: Icon(icon, size: 18, color: const Color(0xFFD1D4CD)),
            onPressed: onPressed,
          ),
        );
    return ColoredBox(
      color: kCanvas,
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, box) => Padding(
              padding: const EdgeInsets.fromLTRB(30, 18, 30, 4),
              child: box.maxWidth >= 1280
                  ? Row(
                      children: [
                        brand,
                        const SizedBox(width: 20),
                        Expanded(
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: navigation,
                            ),
                          ),
                        ),
                        const SizedBox(width: 20),
                        account,
                      ],
                    )
                  : Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [brand, account],
                        ),
                        const SizedBox(height: 12),
                        navigation,
                      ],
                    ),
            ),
          ),
          Expanded(
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 18, right: 2),
                  child: Container(
                    width: 48,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    decoration: BoxDecoration(
                      color: kInk,
                      borderRadius: BorderRadius.circular(30),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        railButton(
                          FluentIcons.shopping_cart,
                          'New sale',
                          () => _select(2),
                        ),
                        const SizedBox(height: 12),
                        railButton(
                          FluentIcons.product_list,
                          'Open stock',
                          () => _select(1),
                        ),
                        const SizedBox(height: 12),
                        railButton(
                          FluentIcons.history,
                          'View sales history',
                          () => _select(3),
                        ),
                        if (admin) ...[
                          const SizedBox(height: 12),
                          railButton(
                            FluentIcons.settings,
                            'Settings',
                            () => _select(pages.length - 1),
                          ),
                        ],
                        const Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: 14,
                            horizontal: 12,
                          ),
                          child: Divider(
                            style: DividerThemeData(
                              decoration: BoxDecoration(
                                color: Color(0xFF454941),
                              ),
                            ),
                          ),
                        ),
                        railButton(
                          FluentIcons.sign_out,
                          'Sign out (${Session.user?.name ?? ''})',
                          _logout,
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: Stack(
                    children: [
                      for (final entry in _opened.entries)
                        Positioned.fill(
                          child: ScreenReveal(
                            key: ValueKey('page-${entry.key}'),
                            active: entry.key == _index,
                            child: entry.value,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
