import 'package:flutter/material.dart';

import '../main.dart';
import '../pipeline.dart';
import '../theme.dart';
import 'result.dart';
import 'sessions.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late Future<List<Analysis>> recent = Pipeline.instance.list();

  void _refresh() => setState(() => recent = Pipeline.instance.list());

  @override
  Widget build(BuildContext context) {
    return ListView(padding: EdgeInsets.zero, children: [
      LeatherPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Text('mov', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: C.paper50)),
            const Text('x', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: Color(0xFFFF5A1F))),
            const Spacer(),
            const Eyebrow('BowlSense V1', color: C.leather100),
          ]),
          const SizedBox(height: 14),
          const Text('Read the action.\nFind the release.',
              style: TextStyle(fontSize: 36, height: 1.0, fontWeight: FontWeight.w800, color: C.paper50)),
          const SizedBox(height: 10),
          const Text('Record one side-on delivery at 240 fps. movx finds Arm Horizontal and Ball Release on the phone, frame by frame.',
              style: TextStyle(fontSize: 13, height: 1.5, color: C.paper100)),
          const SizedBox(height: 16),
          const SeamRule(),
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
            onPressed: () => Shell.goTab(context, 3),
            icon: const Icon(Icons.photo_camera_outlined, size: 18),
            label: const Text('Camera positioning guide'),
            style: TextButton.styleFrom(foregroundColor: C.ink700, minimumSize: const Size.fromHeight(44)),
          ),
          const SizedBox(height: 20),
          SectionHeading('Recent sessions',
              eyebrow: 'Scorebook',
              action: TextButton(onPressed: () => Shell.goTab(context, 2), child: const Text('View all'))),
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
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => ResultScreen(analysis: a)));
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
