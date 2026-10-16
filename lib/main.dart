import 'package:flutter/material.dart';

import 'data/database.dart';
import 'screens/products_screen.dart';

late final AppDatabase db;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  db = AppDatabase();
  runApp(const MotorshopApp());
}

class MotorshopApp extends StatelessWidget {
  const MotorshopApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Motorshop Inventory',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.red.shade800, useMaterial3: true),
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
    final pages = [
      const ProductsScreen(),
      const _ComingSoon('Point of Sale'),
      const _ComingSoon('Invoices'),
      const _ComingSoon('Suppliers & Purchasing'),
      const _ComingSoon('Reports'),
    ];
    return Scaffold(
      body: Row(children: [
        NavigationRail(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() => _index = i),
          labelType: NavigationRailLabelType.all,
          destinations: const [
            NavigationRailDestination(icon: Icon(Icons.inventory_2), label: Text('Stock')),
            NavigationRailDestination(icon: Icon(Icons.point_of_sale), label: Text('POS')),
            NavigationRailDestination(icon: Icon(Icons.receipt_long), label: Text('Invoices')),
            NavigationRailDestination(icon: Icon(Icons.local_shipping), label: Text('Suppliers')),
            NavigationRailDestination(icon: Icon(Icons.bar_chart), label: Text('Reports')),
          ],
        ),
        const VerticalDivider(width: 1),
        Expanded(child: pages[_index]),
      ]),
    );
  }
}

class _ComingSoon extends StatelessWidget {
  const _ComingSoon(this.title);
  final String title;

  @override
  Widget build(BuildContext context) =>
      Center(child: Text('$title — coming next', style: Theme.of(context).textTheme.titleLarge));
}
