import 'package:flutter/material.dart';

import '../main.dart';
import '../demo.dart';
import '../pipeline.dart';
import '../brand.dart';
import '../role_widgets.dart';
import '../store.dart';
import '../theme.dart';
import 'result.dart';
import 'sessions.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late Future<List<Analysis>> recent = Store.instance.deliveries();

  void _refresh() => setState(() => recent = Store.instance.deliveries());

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Store.instance, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    return ListView(padding: EdgeInsets.zero, children: [
      BrandPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Wordmark(height: 26, color: C.paper50),
            const Spacer(),
            const Eyebrow('BowlSense V1', color: C.leather100),
            const SizedBox(width: 12),
            const AccountButton(),
          ]),
          const SizedBox(height: 14),
          const Text('Read the action.\nFind the release.',
              style: TextStyle(fontSize: 36, height: 1.0, fontWeight: FontWeight.w800, color: C.paper50)),
          const SizedBox(height: 10),
          const Text('Record one side-on delivery at 240 fps. movx finds Arm Horizontal and Ball Release on the phone, frame by frame.',
              style: TextStyle(fontSize: 13, height: 1.5, color: C.paper100)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton.icon(
            onPressed: () => Shell.goTab(context, 1),
            icon: const Icon(Icons.camera),
            label: const Text('Analyze a delivery'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => Shell.goTab(context, 4),
            icon: const Icon(Icons.photo_camera_outlined, size: 18),
            label: const Text('Camera positioning guide'),
            style: TextButton.styleFrom(foregroundColor: C.ink700, minimumSize: const Size.fromHeight(44)),
          ),
          TextButton.icon(
            onPressed: () => Demo.run(context),
            icon: const Icon(Icons.movie_outlined, size: 18),
            label: const Text('Try the demo clip'),
            style: TextButton.styleFrom(foregroundColor: C.ink700, minimumSize: const Size.fromHeight(44)),
          ),
          const SizedBox(height: 20),
          _SquadStrip(onOpen: () => Shell.goTab(context, 2)),
          const SizedBox(height: 20),
          SectionHeading('Recent sessions',
              eyebrow: 'Scorebook',
              action: TextButton(onPressed: () => Shell.goTab(context, 3), child: const Text('View all'))),
          const SizedBox(height: 8),
          const Divider(),
          FutureBuilder<List<Analysis>>(
            future: recent,
            builder: (context, snap) {
              final items = (snap.data ?? []).take(3).toList();
              if (snap.connectionState != ConnectionState.done) return const SizedBox(height: 64);
              if (items.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text('No deliveries yet. Analyze one to start your scorebook.', style: TextStyle(color: C.ink500)),
                );
              }
              return Column(
                children: [
                  for (final a in items)
                    AnalysisRow(a, onTap: () async {
                      await openAnalysis(context, a);
                      _refresh();
                    }),
                ],
              );
            },
          ),
          const SizedBox(height: 24),
          const Divider(),
          const SizedBox(height: 12),
          const Text(disclaimer, style: TextStyle(fontSize: 11, color: C.ink500, height: 1.4)),
          const SizedBox(height: 24),
        ]),
      ),
    ]);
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
