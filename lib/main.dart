import 'dart:ui' show PlatformDispatcher;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/material.dart' as m;
import 'package:window_manager/window_manager.dart';

import 'data/database.dart';
import 'screens/dashboard_screen.dart';
import 'screens/invoices_screen.dart';
import 'screens/login_screen.dart';
import 'screens/pos_screen.dart';
import 'screens/products_screen.dart';
import 'screens/reports_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/suppliers_screen.dart';
import 'screens/ui.dart';
import 'services/session.dart';
import 'services/startup.dart';

/// Opened by [StartupGate] (not here) so a slow or broken database shows an error, not a blank window.
late AppDatabase db;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (d) {
    FlutterError.presentError(d);
    logError('flutter', d.exception, d.stack);
  };
  PlatformDispatcher.instance.onError = (e, s) {
    logError('uncaught', e, s);
    return true;
  };

  await windowManager.ensureInitialized();
  await windowManager.waitUntilReadyToShow(
    const WindowOptions(title: 'Motorshop', minimumSize: Size(1100, 700)),
    () async {
      await windowManager.maximize();
      await windowManager.show();
      await windowManager.focus();
    },
  );

  runApp(const MotorshopApp());
}

class MotorshopApp extends StatelessWidget {
  const MotorshopApp({super.key});

  @override
  Widget build(BuildContext context) {
    return FluentApp(
      title: 'Motorshop',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.light,
      localizationsDelegates: const [
        FluentLocalizations.delegate,
        m.DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      theme: FluentThemeData(
        accentColor: Colors.red,
        scaffoldBackgroundColor: const Color(0xFFF6F6F7),
        visualDensity: VisualDensity.standard,
      ),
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

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  void _logout() {
    Session.user = null;
    Navigator.of(
      context,
    ).pushReplacement(FluentPageRoute(builder: (_) => const LoginScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final admin = Session.isAdmin;
    PaneItem item(IconData icon, String title, Widget body) =>
        PaneItem(icon: Icon(icon), title: Text(title), body: body);

    final items = <NavigationPaneItem>[
      item(
        FluentIcons.home,
        'Dashboard',
        DashboardScreen(onOpenStock: () => setState(() => _index = 1)),
      ),
      item(FluentIcons.product_list, 'Stock', const ProductsScreen()),
      PaneItemSeparator(),
      item(FluentIcons.shopping_cart, 'Point of Sale', const PosScreen()),
      item(FluentIcons.invoice, 'Invoices', const InvoicesScreen()),
      if (admin)
        item(FluentIcons.delivery_truck, 'Suppliers', const SuppliersScreen()),
      if (admin) item(FluentIcons.bar_chart4, 'Reports', const ReportsScreen()),
    ];

    return NavigationView(
      pane: NavigationPane(
        selected: _index,
        onChanged: (i) => setState(() => _index = i),
        displayMode: PaneDisplayMode.expanded,
        size: const NavigationPaneSize(openWidth: 220),
        header: Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 0, 12),
          child: Text(
            Session.shopName.toUpperCase(),
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.5,
            ),
          ),
        ),
        items: items,
        footerItems: [
          if (admin)
            item(FluentIcons.settings, 'Settings', const SettingsScreen()),
          PaneItemAction(
            icon: const Icon(FluentIcons.sign_out),
            title: Text('Sign out (${Session.user?.name ?? ''})'),
            onTap: _logout,
          ),
        ],
      ),
    );
  }
}
