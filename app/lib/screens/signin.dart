import 'package:flutter/material.dart';

import '../brand.dart';
import '../store.dart';
import '../theme.dart';

/// First screen: choose the coach or admin side and give a name.
/// There is no server sign-in yet, so this sets up a profile on this phone.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});
  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  Role role = Role.coach;
  final name = TextEditingController();
  final academy = TextEditingController();

  bool get ready => name.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: EdgeInsets.zero, children: [
          BrandPanel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Wordmark(height: 26, color: C.paper50),
              const SizedBox(height: 28),
              const Text('Who is using\nthis phone?',
                  style: TextStyle(fontSize: 34, height: 1.02, fontWeight: FontWeight.w800, color: C.paper50)),
              const SizedBox(height: 10),
              const Text('Coaches record and review their bowlers. Admins look after the data, the review queue and the screening settings.',
                  style: TextStyle(fontSize: 13, height: 1.5, color: C.paper100)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Eyebrow('Sign in as'),
              const SizedBox(height: 8),
              _RoleOption(
                selected: role == Role.coach,
                icon: Icons.sports_cricket_outlined,
                title: 'Coach',
                body: 'Record deliveries, keep a squad, review each bowler over time.',
                onTap: () => setState(() => role = Role.coach),
              ),
              const SizedBox(height: 8),
              _RoleOption(
                selected: role == Role.admin,
                icon: Icons.admin_panel_settings_outlined,
                title: 'Admin',
                body: 'Review flagged deliveries, confirm labels, set screening thresholds, manage coaches.',
                onTap: () => setState(() => role = Role.admin),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: name,
                onChanged: (_) => setState(() {}),
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Your name', border: OutlineInputBorder()),
              ),
              if (role == Role.coach) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: academy,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Academy or club (optional)', border: OutlineInputBorder()),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: ready
                    ? () => Store.instance.signIn(Account(role: role, name: name.text.trim(), academy: academy.text.trim()))
                    : null,
                child: Text(role == Role.coach ? 'Continue as coach' : 'Continue as admin'),
              ),
              const SizedBox(height: 14),
              const Text('Your profile stays on this phone. Online accounts come with the server sign-in.',
                  style: TextStyle(fontSize: 12, color: C.ink500, height: 1.4)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _RoleOption extends StatelessWidget {
  const _RoleOption({required this.selected, required this.icon, required this.title, required this.body, required this.onTap});
  final bool selected;
  final IconData icon;
  final String title, body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected ? C.paper100 : C.paper50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? C.ink900 : C.paper300, width: selected ? 1.5 : 1),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 22, color: C.ink900),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: C.ink900)),
                const SizedBox(height: 2),
                Text(body, style: const TextStyle(fontSize: 12.5, color: C.ink700, height: 1.4)),
              ]),
            ),
            const SizedBox(width: 8),
            Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked, size: 20, color: selected ? C.ink900 : C.ink300),
          ]),
        ),
      );
}
