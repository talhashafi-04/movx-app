import 'package:flutter/material.dart';

import 'store.dart';
import 'theme.dart';

/// Round initials badge for a bowler.
class BowlerAvatar extends StatelessWidget {
  const BowlerAvatar(this.b, {super.key, this.size = 40});
  final Bowler b;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: C.paper100, border: Border.all(color: C.paper300)),
        child: Text(b.initials, style: TextStyle(fontSize: size * 0.34, fontWeight: FontWeight.w700, color: C.ink900)),
      );
}

/// Consent shown by icon and word, not colour alone (NFR-U3).
class ConsentPill extends StatelessWidget {
  const ConsentPill(this.consent, {super.key});
  final bool consent;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(consent ? Icons.verified_user_outlined : Icons.gpp_maybe_outlined, size: 14, color: consent ? C.turf : C.ochre),
        const SizedBox(width: 4),
        Text(consent ? 'Consent recorded' : 'No consent yet', style: TextStyle(fontSize: 12, color: consent ? C.turf : C.ochre)),
      ]);
}

/// A row of numbers with small labels, divided by hairlines.
class StatRow extends StatelessWidget {
  const StatRow(this.items, {super.key});
  final List<(String value, String label)> items;
  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
            border: Border.symmetric(horizontal: BorderSide(color: C.paper300))),
        child: IntrinsicHeight(
          child: Row(children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const VerticalDivider(width: 1, color: C.paper300),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(i == 0 ? 0 : 12, 12, 8, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(items[i].$1,
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: C.ink900, height: 1.1)),
                    const SizedBox(height: 2),
                    Text(items[i].$2, style: const TextStyle(fontSize: 11.5, color: C.ink500)),
                  ]),
                ),
              ),
            ],
          ]),
        ),
      );
}

/// Ink header with a big title, used at the top of the coach and admin home tabs.
class RoleHeader extends StatelessWidget {
  const RoleHeader({super.key, required this.eyebrow, required this.title, this.body, this.trailing});
  final String eyebrow, title;
  final String? body;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => BrandPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Eyebrow(eyebrow, color: C.leather100), const Spacer(), ?trailing]),
          const SizedBox(height: 10),
          Text(title, style: const TextStyle(fontSize: 30, height: 1.05, fontWeight: FontWeight.w800, color: C.paper50)),
          if (body != null) ...[
            const SizedBox(height: 8),
            Text(body!, style: const TextStyle(fontSize: 13, height: 1.5, color: C.paper100)),
          ],
        ]),
      );
}

/// Pick a bowler from the squad. Bowlers without consent are shown but can't be picked when [needConsent].
Future<Bowler?> pickBowler(BuildContext context, {bool needConsent = false, String? current}) {
  final s = Store.instance;
  return showModalBottomSheet<Bowler>(
    context: context,
    backgroundColor: C.paper50,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.7),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 16, 20, 16), children: [
          const Text('Which bowler?', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: C.ink900)),
          const SizedBox(height: 8),
          if (s.bowlers.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('Your squad is empty. Add a bowler in the Squad tab first.', style: TextStyle(color: C.ink500)),
            ),
          for (final b in s.bowlers)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: BowlerAvatar(b, size: 36),
              title: Text(b.alias, style: const TextStyle(color: C.ink900)),
              subtitle: needConsent && !b.consent
                  ? const Text('Record consent in their profile first', style: TextStyle(fontSize: 12, color: C.ochre))
                  : Text('${b.armLabel} ${b.styleLabel}', style: const TextStyle(fontSize: 12, color: C.ink500)),
              trailing: b.id == current ? const Icon(Icons.check, color: C.ink900) : null,
              enabled: !needConsent || b.consent,
              onTap: () => Navigator.pop(c, b),
            ),
        ]),
      ),
    ),
  );
}

/// Profile sheet: who is signed in, and a way to switch role.
Future<void> showAccountSheet(BuildContext context) {
  final a = Store.instance.account;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: C.paper50,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(shape: BoxShape.circle, color: C.paper100, border: Border.all(color: C.paper300)),
              child: Icon(a?.role == Role.admin ? Icons.admin_panel_settings_outlined : Icons.person_outline, color: C.ink700),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a?.name ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: C.ink900)),
                Text(
                    [a?.role == Role.admin ? 'Admin' : 'Coach', if ((a?.academy ?? '').isNotEmpty) a!.academy].join(' · '),
                    style: const TextStyle(fontSize: 13, color: C.ink500)),
              ]),
            ),
          ]),
          const SizedBox(height: 16),
          const Text('Profile kept on this phone. Signing out keeps your squad and deliveries.',
              style: TextStyle(fontSize: 12, color: C.ink500, height: 1.4)),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () {
              Navigator.pop(c);
              Store.instance.signOut();
            },
            icon: const Icon(Icons.logout, size: 18),
            label: const Text('Sign out or switch role'),
          ),
        ]),
      ),
    ),
  );
}

/// Small round button for the account, on the ink header.
class AccountButton extends StatelessWidget {
  const AccountButton({super.key});
  @override
  Widget build(BuildContext context) {
    final a = Store.instance.account;
    final initial = (a?.name.isNotEmpty ?? false) ? a!.name[0].toUpperCase() : '?';
    return InkWell(
      onTap: () => showAccountSheet(context),
      customBorder: const CircleBorder(),
      child: Container(
        width: 32,
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.leather100.withValues(alpha: 0.6))),
        child: Text(initial, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.paper50)),
      ),
    );
  }
}

String shortDate(DateTime d) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${m[d.month - 1]}';
}
