import 'package:flutter/material.dart';

import 'screens/signin.dart';
import 'store.dart';
import 'theme.dart';

/// Round initials badge for a bowler.
class BowlerAvatar extends StatelessWidget {
  const BowlerAvatar(this.b, {super.key, this.size = 40});
  final Bowler b;
  final double size;
  @override
  Widget build(BuildContext context) {
    // The circle grows with the text size (up to 1.6x), and the initials always fit inside it.
    final s = size * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    return Container(
      width: s,
      height: s,
      alignment: Alignment.center,
      padding: EdgeInsets.all(s * 0.12),
      decoration: BoxDecoration(shape: BoxShape.circle, color: C.paper100, border: Border.all(color: C.paper300)),
      child: FittedBox(
        child: Text(b.initials,
            textScaler: TextScaler.noScaling,
            style: TextStyle(fontSize: s * 0.34, fontWeight: FontWeight.w700, color: C.ink900)),
      ),
    );
  }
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

/// Pick a bowler from the squad. Bowlers without current consent (missing, or due for its yearly review) are
/// shown but can't be picked when [needConsent].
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
              subtitle: needConsent && !b.canRecord
                  ? Text(b.consent ? 'Consent is due for its yearly review (Edit in their profile)' : 'Record consent in their profile first',
                      style: const TextStyle(fontSize: 12, color: C.ochre))
                  : Text('${b.armLabel} ${b.styleLabel}', style: const TextStyle(fontSize: 12, color: C.ink500)),
              trailing: b.id == current ? const Icon(Icons.check, color: C.ink900) : null,
              enabled: !needConsent || b.canRecord,
              onTap: () => Navigator.pop(c, b),
            ),
        ]),
      ),
    ),
  );
}

/// Account sheet: who is signed in, what is waiting to upload, password and sign out.
Future<void> showAccountSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: C.paper50,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: ListenableBuilder(
        listenable: Store.instance,
        builder: (c, _) {
          final s = Store.instance;
          final a = s.account;
          if (a == null) return const SizedBox.shrink();
          if (a.onPhone) return _phoneAccount(context, c, a);
          final coach = a.role == Role.coach;
          final last = s.lastSync;
          final status = s.syncing
              ? 'Syncing now'
              : s.pending > 0
                  ? '${s.pending} change${s.pending == 1 ? '' : 's'} waiting to upload'
                  : last == null
                      ? 'Not synced yet'
                      : 'Up to date · synced ${shortDate(last)}, ${last.hour.toString().padLeft(2, '0')}:${last.minute.toString().padLeft(2, '0')}';
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: C.paper100, border: Border.all(color: C.paper300)),
                  child: Icon(coach ? Icons.person_outline : Icons.admin_panel_settings_outlined, color: C.ink700),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(a.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: C.ink900)),
                    Text([coach ? 'Coach' : 'Admin', if (a.academy.isNotEmpty) a.academy].join(' · '),
                        style: const TextStyle(fontSize: 13, color: C.ink500)),
                    Text(a.email, style: const TextStyle(fontSize: 12, color: C.ink500)),
                  ]),
                ),
              ]),
              const SizedBox(height: 16),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(s.syncProblem != null ? Icons.cloud_off_outlined : Icons.cloud_done_outlined,
                    color: s.syncProblem != null ? C.ochre : C.turf),
                title: Text(status, style: const TextStyle(fontSize: 14)),
                subtitle: Text(
                    [if (s.syncProblem != null) s.syncProblem!, 'Server: ${Store.instance.server.replaceFirst(RegExp(r'^https?://'), '')}']
                        .join('\n'),
                    style: const TextStyle(fontSize: 12, height: 1.4)),
                trailing: TextButton(onPressed: s.syncing ? null : s.refresh, child: const Text('Sync now')),
              ),
              if (coach)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: s.autoUpload,
                  onChanged: s.setAutoUpload,
                  title: const Text('Upload deliveries after analysis', style: TextStyle(fontSize: 14)),
                  subtitle: const Text('Off: you upload each one from its result.', style: TextStyle(fontSize: 12)),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.password_outlined, color: C.ink700),
                title: const Text('Change password', style: TextStyle(fontSize: 14)),
                onTap: () {
                  Navigator.pop(c);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const ChangePasswordScreen(forced: false)));
                },
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  if (s.pending > 0) {
                    final ok = await showDialog<bool>(
                      context: c,
                      builder: (d) => AlertDialog(
                        title: const Text('Sign out with changes waiting?'),
                        content: Text('${s.pending} change${s.pending == 1 ? ' hasn\'t' : 's haven\'t'} reached the server yet. '
                            'They are sent the next time you sign in on this phone with the same account.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Stay signed in')),
                          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Sign out')),
                        ],
                      ),
                    );
                    if (ok != true) return;
                  }
                  if (c.mounted) Navigator.pop(c);
                  await s.signOut();
                },
                icon: const Icon(Icons.logout, size: 18),
                label: const Text('Sign out'),
              ),
              const SizedBox(height: 6),
              const Text('Deliveries saved on this phone stay on it after you sign out.',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: C.ink500)),
            ]),
          );
        },
      ),
    ),
  );
}

/// Phone mode: one person, no sign-in. Switch between the coach and admin views, or connect a team server.
Widget _phoneAccount(BuildContext context, BuildContext sheet, Account a) {
  final coach = a.role == Role.coach;
  return SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(shape: BoxShape.circle, color: C.paper100, border: Border.all(color: C.paper300)),
          child: Icon(coach ? Icons.person_outline : Icons.admin_panel_settings_outlined, color: C.ink700),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(a.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: C.ink900)),
            Text([coach ? 'Coach view' : 'Admin view', if (a.academy.isNotEmpty) a.academy].join(' · '),
                style: const TextStyle(fontSize: 13, color: C.ink500)),
          ]),
        ),
      ]),
      const SizedBox(height: 16),
      const Divider(),
      const ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.phone_android, color: C.turf),
        title: Text('On this phone only', style: TextStyle(fontSize: 14)),
        subtitle: Text('Squad, sessions and every delivery are saved here. Nothing is uploaded.', style: TextStyle(fontSize: 12, height: 1.4)),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(coach ? Icons.admin_panel_settings_outlined : Icons.sports_cricket_outlined, color: C.ink700),
        title: Text(coach ? 'Switch to the admin view' : 'Switch to the coach view', style: const TextStyle(fontSize: 14)),
        subtitle: Text(coach ? 'Review queue, dataset bins and screening settings' : 'Record and review your bowlers',
            style: const TextStyle(fontSize: 12)),
        onTap: () {
          Navigator.pop(sheet);
          Store.instance.switchRole(coach ? Role.admin : Role.coach);
        },
      ),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        onPressed: () {
          Navigator.pop(sheet);
          connectTeamServer(context);
        },
        icon: const Icon(Icons.link, size: 18),
        label: const Text('Connect to a team server'),
      ),
      const SizedBox(height: 6),
      const Text('Gives each coach an account and one shared review queue. Your squad and sessions come along.',
          textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: C.ink500, height: 1.4)),
    ]),
  );
}

/// Small round button for the account, on the ink header.
class AccountButton extends StatelessWidget {
  const AccountButton({super.key});
  @override
  Widget build(BuildContext context) {
    final a = Store.instance.account;
    final initial = (a?.name.isNotEmpty ?? false) ? a!.name[0].toUpperCase() : '?';
    return Semantics(
      button: true,
      container: true,
      label: 'Account',
      excludeSemantics: true,
      child: InkWell(
        onTap: () => showAccountSheet(context),
        customBorder: const CircleBorder(),
        child: Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.leather100.withValues(alpha: 0.6))),
          child: Text(initial, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.paper50)),
        ),
      ),
    );
  }
}

String shortDate(DateTime d) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${m[d.month - 1]}';
}
