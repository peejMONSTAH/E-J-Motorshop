import 'package:fluent_ui/fluent_ui.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/session.dart';
import 'ui.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _pin = TextEditingController();
  final _pinFocus = FocusNode();
  int? _userId;
  String? _error;
  bool _defaultPin = false;

  @override
  void initState() {
    super.initState();
    db.watchUsers().first.then((users) {
      final admin = users.where((u) => u.role == 'admin').firstOrNull;
      setState(() {
        _userId = users.where((u) => u.active).firstOrNull?.id;
        _defaultPin = admin != null && admin.pinHash == hashPin('1234');
      });
    });
  }

  Future<void> _login() async {
    if (_userId == null) return;
    final u = await db.login(_userId!, _pin.text.trim());
    if (!mounted) return;
    if (u == null) {
      setState(() => _error = 'Wrong PIN');
      _pin.clear();
      _pinFocus.requestFocus();
      return;
    }
    Session.user = u;
    Navigator.of(
      context,
    ).pushReplacement(FluentPageRoute(builder: (_) => const HomeShell()));
  }

  @override
  Widget build(BuildContext context) {
    return ScaffoldPage(
      content: Center(
        child: SizedBox(
          width: 360,
          child: Panel(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  Session.shopName,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Sign in to continue',
                  style: TextStyle(color: kMuted),
                ),
                const SizedBox(height: 24),
                StreamBuilder<List<User>>(
                  stream: db.watchUsers(),
                  builder: (_, snap) => InfoLabel(
                    label: 'User',
                    child: ComboBox<int>(
                      value: _userId,
                      isExpanded: true,
                      items: [
                        for (final u in (snap.data ?? const <User>[]).where(
                          (u) => u.active,
                        ))
                          ComboBoxItem(value: u.id, child: Text(u.name)),
                      ],
                      onChanged: (v) {
                        setState(() => _userId = v);
                        _pinFocus.requestFocus();
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                InfoLabel(
                  label: 'PIN',
                  child: PasswordBox(
                    controller: _pin,
                    focusNode: _pinFocus,
                    autofocus: true,
                    onSubmitted: (_) => _login(),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: const TextStyle(color: Color(0xFFB91C1C)),
                  ),
                ],
                const SizedBox(height: 20),
                SizedBox(
                  height: 40,
                  child: FilledButton(
                    onPressed: _login,
                    child: const Text('Sign in'),
                  ),
                ),
                if (_defaultPin) ...[
                  const SizedBox(height: 16),
                  const InfoBar(
                    title: Text('First time?'),
                    content: Text(
                      'Sign in as Admin with PIN 1234, then change it in Settings.',
                    ),
                    severity: InfoBarSeverity.info,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
