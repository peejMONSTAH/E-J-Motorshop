import 'package:fluent_ui/fluent_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'data/database.dart';
import 'screens/dashboard_screen.dart';
import 'screens/pos_screen.dart';
import 'screens/products_screen.dart';

late final AppDatabase db;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  db = AppDatabase();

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
      theme: FluentThemeData(
        accentColor: Colors.red,
        scaffoldBackgroundColor: const Color(0xFFF6F6F7),
        visualDensity: VisualDensity.standard,
      ),
      home: const HomeShell(),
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

  @override
  Widget build(BuildContext context) {
    return NavigationView(
      pane: NavigationPane(
        selected: _index,
        onChanged: (i) => setState(() => _index = i),
        displayMode: PaneDisplayMode.expanded,
        size: const NavigationPaneSize(openWidth: 220),
        header: const Padding(
          padding: EdgeInsets.fromLTRB(4, 8, 0, 12),
          child: Text('MOTORSHOP',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 1.5)),
        ),
        items: [
          PaneItem(
            icon: const Icon(FluentIcons.home),
            title: const Text('Dashboard'),
            body: DashboardScreen(onOpenStock: () => setState(() => _index = 1)),
          ),
          PaneItem(
            icon: const Icon(FluentIcons.product_list),
            title: const Text('Stock'),
            body: const ProductsScreen(),
          ),
          PaneItemSeparator(),
          PaneItem(
            icon: const Icon(FluentIcons.shopping_cart),
            title: const Text('Point of Sale'),
            body: const PosScreen(),
          ),
          PaneItem(
            icon: const Icon(FluentIcons.invoice),
            title: const Text('Invoices'),
            body: const _ComingSoon('Invoices'),
          ),
          PaneItem(
            icon: const Icon(FluentIcons.delivery_truck),
            title: const Text('Suppliers'),
            body: const _ComingSoon('Suppliers & Purchasing'),
          ),
          PaneItem(
            icon: const Icon(FluentIcons.bar_chart4),
            title: const Text('Reports'),
            body: const _ComingSoon('Reports'),
          ),
        ],
      ),
    );
  }
}

class _ComingSoon extends StatelessWidget {
  const _ComingSoon(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return ScaffoldPage(
      header: PageHeader(title: Text(title)),
      content: Center(
        child: Text('Coming next', style: FluentTheme.of(context).typography.bodyLarge),
      ),
    );
  }
}
