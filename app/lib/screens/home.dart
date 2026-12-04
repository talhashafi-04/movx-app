import 'package:flutter/material.dart';

import '../main.dart';
import '../demo.dart';
import '../pipeline.dart';
import '../brand.dart';
import '../role_widgets.dart';
import '../store.dart';
import '../measurement.dart';
import '../theme.dart';
import '../widgets.dart';
import 'analyze.dart';
import 'learn.dart';
import 'result.dart';
import 'sessions.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Future<List<Analysis>> get recent => Store.instance.cachedDeliveries();


  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Store.instance, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    return ListView(padding: EdgeInsets.zero, children: [
      // Compact header: the brand, then straight to today's work (UX remove list).
      BrandPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Wordmark(height: 22, color: C.paper50),
            const Spacer(),
            const AccountButton(),
          ]),
          const SizedBox(height: 10),
          const Text('Screen elbow extension from one phone video.',
              style: TextStyle(fontSize: 19, height: 1.2, fontWeight: FontWeight.w700, color: C.paper50)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
        child: FutureBuilder<List<Analysis>>(
          future: recent,
          builder: (context, snap) {
            final all = snap.data ?? [];
            final loading = snap.connectionState != ConnectionState.done;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Today(all),
              const QueueCard(),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => Shell.goTab(context, 1),
                icon: const Icon(Icons.camera),
                label: const Text('Analyze a delivery'),
              ),
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LearnScreen())),
                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                label: const Text('How to film'),
              ),
              const DemoButton(note: false),
              const SizedBox(height: 16),
              _SquadStrip(onOpen: () => Shell.goTab(context, 2)),
              const SizedBox(height: 20),
              SectionHeading('Recent deliveries',
                  eyebrow: 'History',
                  action: TextButton(onPressed: () => Shell.goTab(context, 3), child: const Text('View all'))),
              const SizedBox(height: 8),
              const Divider(),
              if (loading)
                const SkeletonRows(3)
              else if (all.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text('No deliveries yet. Analyze one to start.', style: TextStyle(color: C.ink500)),
                )
              else
                for (final a in all.take(3))
                  AnalysisRow(a, onTap: () => openAnalysis(context, a)),
              const SizedBox(height: 24),
            ]);
          },
        ),
      ),
    ]);
  }
}

/// Today at a glance: deliveries recorded today, how many reach the line, and how many need a frame check.
class _Today extends StatelessWidget {
  const _Today(this.all);
  final List<Analysis> all;
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = all.where((a) => a.createdAt.year == now.year && a.createdAt.month == now.month && a.createdAt.day == now.day).toList();
    final hidden = Store.instance.settings.visualOnly;
    final reach = today.where((a) => a.measurement?.verdict == Verdict.lookCloser).length;
    final check = today.where((a) => a.needsCheck && !a.corrected && !a.reviewed).length;
    final open = Store.instance.openSession;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: C.paper100, borderRadius: BorderRadius.circular(R.card)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Eyebrow('Today'),
        const SizedBox(height: 4),
        Text(
            today.isEmpty
                ? 'Nothing recorded yet today.'
                : '${today.length} deliver${today.length == 1 ? 'y' : 'ies'}'
                    '${hidden || reach == 0 ? '' : ', $reach reach${reach == 1 ? 'es' : ''} the 15° line'}'
                    '${check > 0 ? ', $check to check' : ''}.',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: C.ink900)),
        if (open != null) ...[
          const SizedBox(height: 2),
          Text('Session open: ${sessionTitle(open)}', style: const TextStyle(fontSize: 12.5, color: C.ink700)),
        ],
      ]),
    );
  }
}

/// The coach's squad at a glance: initials of each bowler, and a nudge when consent is missing.
class _SquadStrip extends StatelessWidget {
  const _SquadStrip({required this.onOpen});
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) {
    final s = Store.instance;
    final missing = s.bowlers.where((b) => !b.consent).length;
    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: C.paper300)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Eyebrow('Your squad'),
              const SizedBox(height: 4),
              Text(
                  s.bowlers.isEmpty
                      ? 'Add your bowlers to track each one over time'
                      : '${s.bowlers.length} bowler${s.bowlers.length == 1 ? '' : 's'}${missing > 0 ? ' · $missing need consent' : ''}',
                  style: TextStyle(fontSize: 14, color: missing > 0 ? C.ochre : C.ink900)),
              if (s.bowlers.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(children: [
                  for (final b in s.bowlers.take(6))
                    Padding(padding: const EdgeInsets.only(right: 6), child: BowlerAvatar(b, size: 30)),
                  if (s.bowlers.length > 6) Text('+${s.bowlers.length - 6}', style: const TextStyle(fontSize: 12, color: C.ink500)),
                ]),
              ],
            ]),
          ),
          const Icon(Icons.chevron_right, color: C.ink300),
        ]),
      ),
    );
  }
}
