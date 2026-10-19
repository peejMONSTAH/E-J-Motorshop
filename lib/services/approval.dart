import 'package:fluent_ui/fluent_ui.dart';

import '../main.dart';
import '../screens/ui.dart';
import 'session.dart';

/// Returns the name of whoever approved [action]: the signed-in admin right
/// away, or an admin who types their PIN at the counter. Null if cancelled.
Future<String?> requireAdmin(BuildContext context, String action) async {
  if (Session.isAdmin) return Session.user!.name;
  final pin = TextEditingController();
  String? error;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        Future<void> submit() async {
          final admin = await db.adminWithPin(pin.text.trim());
          if (admin == null) {
            setLocal(() => error = 'Wrong admin PIN');
            pin.clear();
            return;
          }
          await db.audit(
            Session.user?.name,
            'Admin approval',
            '$action · approved by ${admin.name}',
          );
          if (ctx.mounted) Navigator.pop(ctx, admin.name);
        }

        return ContentDialog(
          constraints: const BoxConstraints(maxWidth: 420),
          title: const Text('Admin approval needed'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(action, style: const TextStyle(color: kMuted)),
              const SizedBox(height: 12),
              InfoLabel(
                label: 'Admin PIN',
                child: PasswordBox(
                  controller: pin,
                  autofocus: true,
                  onSubmitted: (_) => submit(),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 6),
                Text(error!, style: const TextStyle(color: Color(0xFFB91C1C))),
              ],
            ],
          ),
          actions: [
            Button(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(onPressed: submit, child: const Text('Approve')),
          ],
        );
      },
    ),
  );
}
