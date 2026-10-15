import 'package:flutter/material.dart';

import '../pipeline.dart';
import '../theme.dart';
import 'result.dart';

String dateLabel(DateTime d) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final hh = d.hour.toString().padLeft(2, '0'), mm = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${m[d.month - 1]} ${d.year}, $hh:$mm';
}

class AnalysisRow extends StatelessWidget {
  const AnalysisRow(this.a, {super.key, required this.onTap});
  final Analysis a;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper300))),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a.bowler.isEmpty ? a.source : a.bowler,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: C.ink900)),
                const SizedBox(height: 2),
                Text(dateLabel(a.createdAt), style: const TextStyle(fontSize: 12, color: C.ink500)),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('AH ${a.ah} · BR ${a.br}', style: const TextStyle(fontFamily: 'monospace', fontSize: 13, color: C.ink900)),
              const SizedBox(height: 2),
              Text('${((a.br - a.ah) / 240 * 1000).round()} ms AH to BR', style: const TextStyle(fontSize: 11, color: C.ink500)),
            ]),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, color: C.ink300),
          ]),
        ),
      );
}

class SessionsScreen extends StatefulWidget {
  const SessionsScreen({super.key});
  @override
  State<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends State<SessionsScreen> {
  late Future<List<Analysis>> all = Pipeline.instance.list();
  void _refresh() => setState(() => all = Pipeline.instance.list());

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Analysis>>(
      future: all,
      builder: (context, snap) {
        final items = snap.data ?? [];
        final groups = <String, List<Analysis>>{};
        for (final a in items) {
          groups.putIfAbsent(dateLabel(a.createdAt).split(',').first, () => []).add(a);
        }
        return ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 24), children: [
          const Text('Sessions', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: C.ink900)),
          const SizedBox(height: 4),
          Text('${items.length} deliveries saved on this phone', style: const TextStyle(color: C.ink500)),
          if (snap.connectionState == ConnectionState.done && items.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: Text('Nothing saved yet.', style: TextStyle(color: C.ink500)),
            ),
          for (final g in groups.entries) ...[
            const SizedBox(height: 20),
            Eyebrow(g.key),
            const SizedBox(height: 6),
            const Divider(),
            for (final a in g.value)
              AnalysisRow(a, onTap: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => ResultScreen(analysis: a)));
                _refresh();
              }),
          ],
        ]);
      },
    );
  }
}
