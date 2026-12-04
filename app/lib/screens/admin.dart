import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../pipeline.dart';
import '../role_widgets.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'result.dart';
import 'sessions.dart';
import 'signin.dart';

/// Admin side: the project and data owner (UC5 dataset preparation, FR-M5-03 thresholds, coach accounts).
/// With a team server everything here is read from and written to it. On this phone only, the same
/// screens cover the deliveries saved on the phone.
class AdminShell extends StatefulWidget {
  const AdminShell({super.key});
  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int tab = 0;
  int version = 0;
  void go(int i) => setState(() {
        tab = i;
        version++;
      });

  @override
  Widget build(BuildContext context) {
    final pages = [
      AdminOverview(key: ValueKey('o$version'), go: go),
      ReviewQueueScreen(key: ValueKey('r$version')),
      CoachesScreen(key: ValueKey('c$version')),
      ScreeningSettingsScreen(key: ValueKey('s$version')),
    ];
    return Scaffold(
      // Only the open tab is built, so each visit loads fresh data and the others cost nothing.
      body: SafeArea(child: pages[tab]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: go,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.space_dashboard_outlined), selectedIcon: Icon(Icons.space_dashboard), label: 'Overview'),
          NavigationDestination(icon: Icon(Icons.fact_check_outlined), selectedIcon: Icon(Icons.fact_check), label: 'Review'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'Accounts'),
          NavigationDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune), label: 'Settings'),
        ],
      ),
    );
  }
}

/// Loads [load] from the server and lays out what [builder] makes of it under [top]. Shows a spinner
/// meanwhile, or the server's error with a way to try again. Pull down to reload.
class _Fetch<T> extends StatefulWidget {
  const _Fetch({super.key, required this.load, required this.builder, this.top});
  final Future<T> Function() load;
  final List<Widget> Function(BuildContext context, T data, Future<void> Function() reload) builder;
  final Widget? top;
  @override
  State<_Fetch<T>> createState() => _FetchState<T>();
}

class _FetchState<T> extends State<_Fetch<T>> {
  late Future<T> future = widget.load();

  Future<void> reload() async {
    final next = widget.load();
    setState(() => future = next);
    try {
      await next;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: future,
        builder: (context, snap) {
          final List<Widget> body;
          if (snap.hasData) {
            body = widget.builder(context, snap.data as T, reload);
          } else if (snap.hasError) {
            final e = snap.error;
            body = [
              const SizedBox(height: 12),
              Icon(e is ApiException && e.offline ? Icons.cloud_off_outlined : Icons.error_outline, color: C.ochre),
              const SizedBox(height: 8),
              Text(e is ApiException ? e.message : 'Something went wrong: $e',
                  textAlign: TextAlign.center, style: const TextStyle(color: C.ink700, height: 1.4)),
              const SizedBox(height: 8),
              Center(child: TextButton(onPressed: reload, child: const Text('Try again'))),
            ];
          } else {
            body = const [SizedBox(height: 40), Center(child: CircularProgressIndicator())];
          }
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: EdgeInsets.zero, physics: const AlwaysScrollableScrollPhysics(), children: [
              ?widget.top,
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body),
              ),
            ]),
          );
        },
      );
}

Widget _title(String title, String sub, {Widget? action}) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: C.ink900))),
          ?action,
        ]),
        const SizedBox(height: 4),
        Text(sub, style: const TextStyle(color: C.ink500, height: 1.4)),
      ]),
    );

void _toast(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// Server times without a zone are UTC.
DateTime _time(Object? v) {
  final s = v as String;
  return DateTime.parse(RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(s) ? s : '${s}Z').toLocal();
}

String _plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

// ---------------------------------------------------------------- overview

/// Counts across every coach, why deliveries get flagged, how the dataset bins fill up, and recent activity.
class AdminOverview extends StatelessWidget {
  const AdminOverview({super.key, required this.go});
  final ValueChanged<int> go;

  @override
  Widget build(BuildContext context) {
    final store = Store.instance;
    final phone = store.onPhone;
    return _Fetch<(Map<String, dynamic>, List<Map<String, dynamic>>)>(
      load: () async {
        final o = store.overview(), log = store.activity();
        return (await o, await log);
      },
      top: RoleHeader(
        eyebrow: 'Admin · ${store.account?.name ?? ''}',
        title: 'Project data',
        body: phone
            ? 'The deliveries saved on this phone, what needs a second look, and how the labelled set is growing.'
            : 'Every coach\'s uploaded deliveries, what needs a second look, and how the labelled set is growing.',
        trailing: const AccountButton(),
      ),
      builder: (context, data, reload) {
        final (o, log) = data;
        final total = o['deliveries'] as int;
        final toReview = o['toReview'] as int;
        final reviewed = o['reviewed'] as int;
        final noConsent = o['bowlersWithoutConsent'] as int;
        final pending = o['coachesPending'] as int;
        List<Widget> bars(String key) => [
              for (final c in (o[key] as List).cast<Map<String, dynamic>>()) _Bar(c['label'] as String, c['count'] as int, total),
            ];
        final recent = log.where((e) => e['action'] != 'user.login').take(12).toList();
        return [
          const SizedBox(height: 4),
          StatRow([
            ('$total', total == 1 ? 'delivery' : 'deliveries'),
            ('$toReview', 'to review'),
            ('$reviewed', reviewed == 1 ? 'label confirmed' : 'labels confirmed'),
          ]),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => go(1),
            icon: const Icon(Icons.fact_check_outlined),
            label: Text(toReview == 0 ? 'Open review queue' : 'Review $toReview flagged deliver${toReview == 1 ? 'y' : 'ies'}'),
          ),
          const SizedBox(height: 28),
          const SectionHeading('Why deliveries are flagged', eyebrow: 'Check reasons'),
          const SizedBox(height: 10),
          ...bars('checkReasons'),
          const SizedBox(height: 28),
          const SectionHeading('Dataset bins', eyebrow: 'Labelled set'),
          const SizedBox(height: 10),
          ...bars('bins'),
          const SizedBox(height: 28),
          SectionHeading(phone ? 'Consent' : 'Consent and accounts',
              eyebrow: 'People', action: TextButton(onPressed: () => go(2), child: const Text('Accounts'))),
          const SizedBox(height: 8),
          const Divider(),
          _Line(
              Icons.groups_outlined,
              phone
                  ? '${_plural(o['bowlers'] as int, 'bowler')} on this phone'
                  : '${_plural(o['coachesActive'] as int, 'active coach', 'active coaches')} · ${_plural(o['bowlers'] as int, 'bowler')}',
              null),
          _Line(Icons.gpp_maybe_outlined,
              noConsent == 0 ? 'Every bowler has consent recorded' : '${_plural(noConsent, 'bowler')} without consent',
              noConsent == 0
                  ? null
                  : phone
                      ? 'They can\'t be recorded until consent is ticked in their profile.'
                      : 'Their deliveries can\'t be uploaded until the coach records consent.',
              warn: noConsent > 0),
          if (!phone)
            _Line(Icons.how_to_reg_outlined,
                pending == 0 ? 'No coach requests waiting' : '${_plural(pending, 'coach request')} waiting', null,
                warn: pending > 0, onTap: pending > 0 ? () => go(2) : null),
          if (!phone) ...[
            const SizedBox(height: 28),
            const SectionHeading('Recent activity', eyebrow: 'Audit log'),
            const SizedBox(height: 8),
            const Divider(),
          ],
          if (!phone && recent.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text('Nothing yet.', style: TextStyle(color: C.ink500)),
            ),
          for (final e in recent)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper200))),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: (e['userName'] as String? ?? '').isEmpty ? 'Server' : e['userName'] as String,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      TextSpan(text: ' ${_activity(e)}'),
                    ]),
                    style: const TextStyle(fontSize: 13, color: C.ink900, height: 1.35),
                  ),
                ),
                const SizedBox(width: 8),
                Text(dateLabel(_time(e['at'])).split(', ').reversed.join(' · '),
                    style: const TextStyle(fontSize: 11.5, color: C.ink500)),
              ]),
            ),
          const SizedBox(height: 20),
          const Text(disclaimer, style: TextStyle(fontSize: 11, color: C.ink500, height: 1.4)),
        ];
      },
    );
  }

  static String _activity(Map<String, dynamic> e) {
    final d = (e['detail'] as Map?) ?? const {};
    return switch (e['action']) {
      'delivery.upload' => 'uploaded a delivery',
      'delivery.review' => 'confirmed a delivery\'s labels as ${d['bin']}',
      'delivery.delete' => 'deleted a delivery',
      'bowler.create' => 'added a bowler',
      'bowler.consent' => d['consent'] == true ? 'recorded a bowler\'s consent' : 'withdrew a bowler\'s consent',
      'bowler.delete' => 'removed a bowler and their deliveries',
      'user.register' => 'asked for a coach account',
      'user.create' => d['role'] == 'admin' ? 'added an admin account' : 'added a coach account',
      'user.update' => switch (d['status']) {
          'active' => 'gave an account access',
          'disabled' => 'disabled an account',
          _ => 'changed an account',
        },
      'user.reset_password' => 'reset someone\'s password',
      'user.password_change' => 'changed their password',
      'settings.screening' => 'changed the screening settings',
      'user.create_admin_cli' || 'user.promote_admin_cli' => 'set up an admin account',
      final a => '$a',
    };
  }
}

class _Bar extends StatelessWidget {
  const _Bar(this.label, this.n, this.total);
  final String label;
  final int n, total;
  @override
  Widget build(BuildContext context) {
    final f = total == 0 ? 0.0 : n / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13, color: C.ink700))),
          Text('$n', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.ink900)),
        ]),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(value: f, minHeight: 6, color: C.ink700, backgroundColor: C.paper200),
        ),
      ]),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.title, this.body, {this.warn = false, this.onTap});
  final IconData icon;
  final String title;
  final String? body;
  final bool warn;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper300))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 20, color: warn ? C.ochre : C.turf),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 14, color: C.ink900)),
                if (body != null) Text(body!, style: const TextStyle(fontSize: 12, color: C.ink500, height: 1.35)),
              ]),
            ),
            if (onTap != null) const Icon(Icons.chevron_right, color: C.ink300),
          ]),
        ),
      );
}

// ---------------------------------------------------------------- review queue

/// Flagged and unreviewed deliveries from every coach. Opening one lets the admin confirm AH/BR and set the bin.
class ReviewQueueScreen extends StatefulWidget {
  const ReviewQueueScreen({super.key});
  @override
  State<ReviewQueueScreen> createState() => _ReviewQueueScreenState();
}

class _ReviewQueueScreenState extends State<ReviewQueueScreen> {
  String filter = 'flagged';
  int version = 0;

  static const filters = {'flagged': 'Flagged', 'unreviewed': 'Not reviewed', 'reviewed': 'Confirmed'};

  /// Confirmed labels as CSV (delivery, coach, bowler, AH/BR frames, bin), copied to the clipboard.
  Future<void> _export() async {
    try {
      final csv = await Store.instance.labelsCsv();
      await Clipboard.setData(ClipboardData(text: csv));
      final rows = csv.trim().split('\n').length - 1;
      if (mounted) _toast(context, '${_plural(rows, 'confirmed label')} copied as CSV');
    } on ApiException catch (e) {
      if (mounted) _toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _Fetch<(List<Analysis>, Map<String, dynamic>)>(
      key: ValueKey('$filter$version'),
      load: () async {
        final items = Store.instance.teamDeliveries(review: filter), o = Store.instance.overview();
        return (await items, await o);
      },
      top: _title('Review queue', 'Confirm the AH and BR frames and sort each clip into clean, degraded or reject.',
          action: TextButton.icon(onPressed: _export, icon: const Icon(Icons.copy_all_outlined, size: 18), label: const Text('Export'))),
      builder: (context, data, reload) {
        final (shown, o) = data;
        final counts = {
          'flagged': o['toReview'] as int,
          'unreviewed': (o['deliveries'] as int) - (o['reviewed'] as int),
          'reviewed': o['reviewed'] as int,
        };
        return [
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final e in filters.entries)
              ChoiceChip(
                label: Text('${e.value} (${counts[e.key]})'),
                selected: filter == e.key,
                showCheckmark: false,
                onSelected: (_) => setState(() => filter = e.key),
              ),
          ]),
          const SizedBox(height: 12),
          const Divider(),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                  filter == 'flagged' ? 'Nothing flagged. Every delivery passed its checks or has been confirmed.' : 'Nothing here.',
                  style: const TextStyle(color: C.ink500)),
            ),
          for (final a in shown) _row(a),
        ];
      },
    );
  }

  Widget _row(Analysis a) {
    final why = [
      if (!a.ahConfident) 'AH',
      if (!a.brConfident) 'BR',
    ];
    final coach = a.json['coachName'] as String? ?? '';
    return Semantics(
      button: true,
      container: true,
      child: InkWell(
        onTap: () async {
          await openAnalysis(context, a, review: true);
          if (mounted) setState(() => version++);
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper300))),
          child: Row(children: [
            Icon(a.reviewed ? Icons.check_circle : (why.isEmpty ? Icons.radio_button_unchecked : Icons.error_outline),
                size: 20, color: a.reviewed ? C.turf : (why.isEmpty ? C.ink300 : C.ochre)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([if (a.bowler.isNotEmpty) a.bowler else 'No bowler', if (coach.isNotEmpty) coach].join(' · '),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: C.ink900)),
                const SizedBox(height: 2),
                Text(
                    a.reviewed
                        ? 'Confirmed · ${a.bin}'
                        : why.isEmpty
                            ? dateLabel(a.createdAt)
                            : 'Check ${why.join(' and ')} · ${dateLabel(a.createdAt)}',
                    style: TextStyle(fontSize: 12, color: why.isNotEmpty && !a.reviewed ? C.ochre : C.ink500)),
              ]),
            ),
            ExtensionTag(a),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, color: C.ink300),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- accounts

/// Accounts: approve coach requests, add coaches or admins, disable access, reset passwords.
/// Bowlers without consent are listed under their coach.
class CoachesScreen extends StatefulWidget {
  const CoachesScreen({super.key});
  @override
  State<CoachesScreen> createState() => _CoachesScreenState();
}

class _CoachesScreenState extends State<CoachesScreen> {
  int version = 0;
  void _reload() => setState(() => version++);

  Future<void> _add() async {
    final made = await showDialog<(String, String)>(context: context, builder: (_) => const _AddAccountDialog());
    if (made == null || !mounted) return;
    _reload();
    await _showPassword(context, made.$1, made.$2);
  }

  @override
  Widget build(BuildContext context) {
    if (Store.instance.onPhone) return const _PhoneAccounts();
    return _Fetch<(List<Map<String, dynamic>>, List<Bowler>)>(
      key: ValueKey(version),
      load: () async {
        final u = Store.instance.coaches.list(), b = Store.instance.teamBowlers();
        return (await u, await b);
      },
      top: _title('Accounts', 'Coaches ask for an account in the app. Approve them here, or add one yourself.',
          action: TextButton.icon(onPressed: _add, icon: const Icon(Icons.person_add_alt, size: 18), label: const Text('Add'))),
      builder: (context, data, reload) {
        final (users, bowlers) = data;
        final pending = users.where((u) => u['status'] == 'pending').toList();
        final coaches = users.where((u) => u['status'] != 'pending' && u['role'] == 'coach').toList();
        final admins = users.where((u) => u['status'] != 'pending' && u['role'] == 'admin').toList();
        final noConsent = bowlers.where((b) => !b.consent).toList();
        Widget rows(List<Map<String, dynamic>> list) =>
            Column(children: [for (final u in list) _UserRow(u, onChanged: _reload)]);
        return [
          Text(
              '${_plural(coaches.where((u) => u['status'] == 'active').length, 'active coach', 'active coaches')} · '
              '${pending.length} waiting · ${_plural(admins.length, 'admin')}',
              style: const TextStyle(fontSize: 13, color: C.ink700)),
          if (pending.isNotEmpty) ...[
            const SizedBox(height: 20),
            const SectionHeading('Waiting for approval', eyebrow: 'Requests'),
            const SizedBox(height: 4),
            const Divider(),
            rows(pending),
          ],
          const SizedBox(height: 20),
          const SectionHeading('Coaches', eyebrow: 'Record deliveries'),
          const SizedBox(height: 4),
          const Divider(),
          if (coaches.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text('No coaches yet.', style: TextStyle(color: C.ink500)),
            ),
          rows(coaches),
          const SizedBox(height: 20),
          const SectionHeading('Admins', eyebrow: 'Look after the data'),
          const SizedBox(height: 4),
          const Divider(),
          rows(admins),
          ..._noConsent(noConsent),
        ];
      },
    );
  }
}

List<Widget> _noConsent(List<Bowler> noConsent) => [
      const SizedBox(height: 28),
      const SectionHeading('Bowlers without consent', eyebrow: 'Consent'),
      const SizedBox(height: 4),
      const Text('They can\'t be recorded or uploaded until consent is ticked in the bowler\'s profile.',
          style: TextStyle(fontSize: 12.5, color: C.ink500, height: 1.4)),
      const SizedBox(height: 8),
      const Divider(),
      if (noConsent.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Text('None. Every bowler has consent recorded.', style: TextStyle(color: C.ink500)),
        ),
      for (final b in noConsent)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: BowlerAvatar(b, size: 36),
          title: Text(b.alias),
          subtitle: Text([if (b.coachName.isNotEmpty) 'Coach ${b.coachName}', if (b.under18) 'under 18, needs a guardian'].join(' · '),
              style: const TextStyle(fontSize: 12)),
          trailing: const ConsentPill(false),
        ),
    ];

/// On this phone only there is one person and no accounts. A team server gives each coach their own.
class _PhoneAccounts extends StatelessWidget {
  const _PhoneAccounts();
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Store.instance,
        builder: (context, _) => ListView(padding: EdgeInsets.zero, children: [
          _title('Accounts', 'movx is running on this phone only. There is no sign-in and nothing leaves the phone.'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration:
                    BoxDecoration(color: C.paper100, borderRadius: BorderRadius.circular(8), border: Border.all(color: C.paper300)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Row(children: [
                    Icon(Icons.dns_outlined, size: 20, color: C.ink700),
                    SizedBox(width: 10),
                    Expanded(
                        child: Text('Give each coach an account',
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: C.ink900))),
                  ]),
                  const SizedBox(height: 6),
                  const Text(
                      'Connect a movx team server to give coaches their own sign-in, collect their uploads in one review '
                      'queue and set the screening values for every phone.',
                      style: TextStyle(fontSize: 13, color: C.ink700, height: 1.45)),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => connectTeamServer(context),
                      icon: const Icon(Icons.link, size: 18),
                      label: const Text('Connect to a team server'),
                    ),
                  ),
                ]),
              ),
              ..._noConsent(Store.instance.bowlers.where((b) => !b.consent).toList()),
            ]),
          ),
        ]),
      );
}

class _UserRow extends StatelessWidget {
  const _UserRow(this.u, {required this.onChanged});
  final Map<String, dynamic> u;
  final VoidCallback onChanged;

  String get id => u['id'] as String;
  String get name => u['name'] as String;
  bool get me => Store.instance.account?.id == id;

  Future<void> _act(BuildContext context, String action) async {
    final api = Store.instance.coaches;
    try {
      switch (action) {
        case 'approve' || 'enable':
          await api.update(id, {'status': 'active'});
          if (context.mounted) _toast(context, action == 'approve' ? '$name can sign in now' : '$name can sign in again');
        case 'decline' || 'disable':
          final ok = await _confirm(
              context,
              action == 'decline' ? 'Decline $name\'s request?' : 'Disable $name?',
              action == 'decline'
                  ? 'They won\'t be able to sign in. You can enable the account later.'
                  : 'They are signed out on every phone and can\'t sign in until you enable the account. Their data stays.',
              action == 'decline' ? 'Decline' : 'Disable');
          if (!ok) return;
          await api.update(id, {'status': 'disabled'});
        case 'reset':
          final ok = await _confirm(context, 'Reset $name\'s password?',
              'They are signed out everywhere and get a temporary password, which you pass on to them.', 'Reset');
          if (!ok) return;
          final pw = await api.resetPassword(id);
          if (context.mounted) await _showPassword(context, name, pw);
      }
      onChanged();
    } on ApiException catch (e) {
      if (context.mounted) _toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = u['status'] as String;
    final (icon, color, word) = switch (status) {
      'pending' => (Icons.hourglass_empty, C.ochre, 'Waiting for approval'),
      'disabled' => (Icons.block, C.ink500, 'Disabled'),
      _ => (Icons.check_circle_outline, C.turf, 'Active'),
    };
    final academy = u['academy'] as String? ?? '';
    final last = u['lastLoginAt'];
    final facts = [
      word,
      if (u['role'] == 'coach' && status != 'pending') '${_plural(u['bowlers'] as int? ?? 0, 'bowler')}, ${u['deliveries'] ?? 0} uploaded',
      if (status == 'pending') 'asked ${shortDate(_time(u['createdAt']))}',
      if (status == 'active' && last != null) 'last in ${shortDate(_time(last))}',
    ];
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper300))),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle, color: C.paper100, border: Border.all(color: C.paper300)),
          child: Text(name.isEmpty ? '?' : name[0].toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w700, color: C.ink900)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(me ? '$name (you)' : name,
                overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: C.ink900)),
            Text([u['email'], if (academy.isNotEmpty) academy].join(' · '),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.ink500)),
            const SizedBox(height: 2),
            Row(children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 4),
              Expanded(
                child: Text(facts.join(' · '),
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: color == C.turf ? C.ink700 : color)),
              ),
            ]),
          ]),
        ),
        if (status == 'pending') TextButton(onPressed: () => _act(context, 'approve'), child: const Text('Approve')),
        if (!me)
          PopupMenuButton<String>(
            tooltip: 'Account actions',
            onSelected: (a) => _act(context, a),
            itemBuilder: (_) => [
              if (status == 'pending') const PopupMenuItem(value: 'decline', child: Text('Decline request')),
              if (status == 'active') const PopupMenuItem(value: 'disable', child: Text('Disable access')),
              if (status == 'disabled') const PopupMenuItem(value: 'enable', child: Text('Enable access')),
              if (status != 'pending') const PopupMenuItem(value: 'reset', child: Text('Reset password')),
            ],
          ),
      ]),
    );
  }
}

Future<bool> _confirm(BuildContext context, String title, String body, String yes) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
        ],
      ),
    ) ??
    false;

Future<void> _showPassword(BuildContext context, String name, String pw) => showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: const Text('Temporary password'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Give this to $name. They pick their own password the first time they sign in. It is not shown again.',
              style: const TextStyle(height: 1.4)),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: C.paper100, borderRadius: BorderRadius.circular(6), border: Border.all(color: C.paper300)),
            child: SelectableText(pw, style: const TextStyle(fontFamily: 'monospace', fontSize: 17, color: C.ink900)),
          ),
        ]),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: pw));
              if (c.mounted) _toast(c, 'Copied');
            },
            child: const Text('Copy'),
          ),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Done')),
        ],
      ),
    );

/// Make a coach or admin account. Pops with (name, temporary password).
class _AddAccountDialog extends StatefulWidget {
  const _AddAccountDialog();
  @override
  State<_AddAccountDialog> createState() => _AddAccountDialogState();
}

class _AddAccountDialogState extends State<_AddAccountDialog> {
  final name = TextEditingController();
  final email = TextEditingController();
  final academy = TextEditingController();
  String role = 'coach';
  bool busy = false;
  String? error;

  bool get ready => name.text.trim().isNotEmpty && email.text.contains('@') && !busy;

  Future<void> _save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final pw = await Store.instance.coaches.create(email: email.text.trim(), name: name.text.trim(), academy: academy.text.trim(), role: role);
      if (mounted) Navigator.pop(context, (name.text.trim(), pw));
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Add an account'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (error != null)
              Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(error!, style: const TextStyle(color: C.ochre))),
            SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'coach', label: Text('Coach')), ButtonSegment(value: 'admin', label: Text('Admin'))],
              selected: {role},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => role = v.first),
            ),
            const SizedBox(height: 12),
            TextField(
                controller: name,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Name')),
            TextField(
                controller: email,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Email')),
            if (role == 'coach')
              TextField(
                  controller: academy,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Academy or club (optional)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: ready ? _save : null, child: const Text('Add')),
        ],
      );
}

// ---------------------------------------------------------------- settings

/// Screening thresholds (FR-M5-03) and the default pose model for every phone, with a preview of their effect.
class ScreeningSettingsScreen extends StatefulWidget {
  const ScreeningSettingsScreen({super.key});
  @override
  State<ScreeningSettingsScreen> createState() => _ScreeningSettingsScreenState();
}

class _ScreeningSettingsScreenState extends State<ScreeningSettingsScreen> {
  ScreeningSettings get st => Store.instance.settings;

  /// The policy being edited; saved as the next version.
  late ScreeningSettings d = st.copy();
  bool busy = false;
  late Future<List<Analysis>> all = _load();

  Future<List<Analysis>> _load() async {
    final store = Store.instance;
    if (store.onPhone) return store.teamDeliveries();
    // Start from what the server has now, in case another admin changed it.
    try {
      final j = await Store.instance.serverScreening();
      if (mounted && !dirty) {
        setState(() {
          st.read(j);
          d = st.copy();
        });
      }
    } on ApiException {
      // Keep the copy on the phone.
    }
    return store.teamDeliveries();
  }

  bool get dirty {
    final a = {...d.toJson()}..remove('version'), b = {...st.toJson()}..remove('version');
    return a.toString() != b.toString();
  }

  bool _flag(Analysis a) =>
      !a.reviewed && (a.ahScore < d.minScore || a.brScore < d.minScore || a.ahSpread > d.maxSpread || a.brSpread > d.maxSpread);

  Future<void> _save() async {
    setState(() => busy = true);
    try {
      await Store.instance.saveScreening(d);
      d = st.copy();
      if (mounted) {
        _toast(context,
            'Saved as policy ${st.version}. ${Store.instance.onPhone ? 'New results use it.' : 'Phones use it from their next sync.'}');
      }
    } on ApiException catch (e) {
      if (mounted) _toast(context, e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _stepper(String text, num value, num step, num lo, num hi, void Function(num) set, {String? unit}) => Row(children: [
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13, color: C.ink700, height: 1.35))),
        IconButton(
            tooltip: 'Less', onPressed: value > lo ? () => setState(() => set(value - step)) : null, icon: const Icon(Icons.remove_circle_outline)),
        Text('${value is double ? value.toStringAsFixed(value < 1 ? 2 : 0) : value}${unit ?? ''}',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 15)),
        IconButton(
            tooltip: 'More', onPressed: value < hi ? () => setState(() => set(value + step)) : null, icon: const Icon(Icons.add_circle_outline)),
      ]);

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 24), children: [
      const Text('Screening settings', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: C.ink900)),
      const SizedBox(height: 4),
      Text(
          '${Store.instance.onPhone ? 'These apply to new results on this phone.' : 'These apply to every coach\'s phone.'} '
          'This is policy ${st.version}; each result records the policy it was analysed with. Unreviewed results are judged '
          'with the current policy.',
          style: const TextStyle(color: C.ink500, height: 1.4)),
      const SizedBox(height: 20),
      const SectionHeading('Event confidence', eyebrow: 'Check'),
      const SizedBox(height: 4),
      Text('AH or BR below ${(d.minScore * 100).round()}% shows Check.', style: const TextStyle(fontSize: 13, color: C.ink700)),
      Slider(
        value: d.minScore.clamp(0.3, 0.9),
        min: 0.3,
        max: 0.9,
        divisions: 12,
        label: '${(d.minScore * 100).round()}%',
        activeColor: C.ink900,
        inactiveColor: C.paper300,
        onChanged: (v) => setState(() => d.minScore = double.parse(v.toStringAsFixed(2))),
      ),
      const SizedBox(height: 12),
      const SectionHeading('Model agreement', eyebrow: 'Check'),
      const SizedBox(height: 4),
      _stepper('The five event models may disagree by up to ${_plural(d.maxSpread, 'frame')}.', d.maxSpread, 1, 0, 10,
          (v) => d.maxSpread = v.toInt()),
      const SizedBox(height: 12),
      FutureBuilder<List<Analysis>>(
        future: all,
        builder: (context, snap) {
          final items = snap.data ?? [];
          if (items.isEmpty) return const SizedBox.shrink();
          final n = items.where(_flag).length;
          return Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.paper100, borderRadius: BorderRadius.circular(8), border: Border.all(color: C.paper300)),
            child: Row(children: [
              const Icon(Icons.insights_outlined, size: 20, color: C.ink700),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                    'With these values, $n of ${items.length} ${Store.instance.onPhone ? 'saved' : 'uploaded'} deliveries would show Check.',
                    style: const TextStyle(fontSize: 13, color: C.ink900)),
              ),
            ]),
          );
        },
      ),
      const SizedBox(height: 24),
      const SectionHeading('Reject a clip when', eyebrow: 'Quality gates'),
      const SizedBox(height: 4),
      _stepper('The bowling arm\'s keypoint confidence is below', d.minArmConf, 0.05, 0.2, 0.8,
          (v) => d.minArmConf = double.parse(v.toStringAsFixed(2))),
      _stepper('The slow-motion tag is below', d.minFps, 20, 60, 240, (v) => d.minFps = v.toInt(), unit: ' fps'),
      _stepper('Arm horizontal to release is shorter than', d.minSpan, 1, 6, 18, (v) => d.minSpan = v.toInt(), unit: ' fr'),
      const SizedBox(height: 16),
      const SectionHeading('Measurement', eyebrow: 'Extension'),
      const SizedBox(height: 4),
      _stepper('Not measurable when the angle jumps between frames by more than', d.maxJump, 5, 15, 60,
          (v) => d.maxJump = v.toDouble(), unit: '°'),
      _stepper('Error band: re-measure with AH and BR moved by up to', d.bandFrames, 1, 0, 3, (v) => d.bandFrames = v.toInt(),
          unit: ' fr'),
      _stepper("Can't tell when the error band is wider than", d.maxBand, 1, 4, 20, (v) => d.maxBand = v.toDouble(), unit: '°'),
      SwitchListTile(
        value: d.visualOnly,
        onChanged: (v) => setState(() => d.visualOnly = v),
        contentPadding: EdgeInsets.zero,
        title: const Text('Visual only', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: C.ink900)),
        subtitle: const Text('Coaches see the frames and the angle curve but no extension number or verdict.',
            style: TextStyle(fontSize: 12.5, color: C.ink500)),
      ),
      const SizedBox(height: 16),
      const SectionHeading('Keep frames', eyebrow: 'Retention'),
      const SizedBox(height: 4),
      _stepper(d.frameDays == 0 ? 'Delivery frames are kept until the delivery is deleted.' : 'Delete delivery frames after',
          d.frameDays, 30, 0, 720, (v) => d.frameDays = v.toInt(), unit: d.frameDays == 0 ? '' : ' days'),
      const Text('Keypoints, the measurement and the curve stay, so trends and the labels export keep working.',
          style: TextStyle(fontSize: 12, color: C.ink500, height: 1.4)),
      const SizedBox(height: 16),
      const SectionHeading('Pose model for the delivery', eyebrow: 'Default'),
      const SizedBox(height: 4),
      RadioGroup<String>(
        groupValue: d.pass2Model,
        onChanged: (v) => setState(() => d.pass2Model = v!),
        child: Column(children: [
          for (final e in Pipeline.pass2Models.entries)
            RadioListTile<String>(value: e.key, title: Text(e.value, style: const TextStyle(fontSize: 14)), contentPadding: EdgeInsets.zero, dense: true),
        ]),
      ),
      const Text('Each result records its pose model, and trends compare deliveries measured with the same one.',
          style: TextStyle(fontSize: 12, color: C.ink500)),
      const SizedBox(height: 24),
      FilledButton(onPressed: dirty && !busy ? _save : null, child: const Text('Save as a new policy')),
      const SizedBox(height: 8),
      TextButton(onPressed: () => setState(() => d = ScreeningSettings()), child: const Text('Back to defaults')),
    ]);
  }
}
