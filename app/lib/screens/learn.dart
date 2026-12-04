import 'package:flutter/material.dart';

import '../theme.dart';

class LearnScreen extends StatelessWidget {
  const LearnScreen({super.key});
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 24), children: const [
        Text('Capture guide', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: C.ink900)),
        SizedBox(height: 8),
        Text('Start with camera position. A stable, side-on view keeps the shoulder, elbow and wrist separated in the image.',
            style: TextStyle(color: C.ink700, height: 1.5)),
        SizedBox(height: 20),
        SectionHeading('Prepare the frame', eyebrow: 'Recording checklist'),
        SizedBox(height: 8),
        _Item('01', 'Set the camera side-on',
            'Place the phone close to perpendicular to the run-up, on the bowling-arm side. Front or rear views cause foreshortening and joint overlap.'),
        _Item('02', 'Keep it still', 'Use a tripod or rest the phone on something solid. Hand shake blurs the arm at 240 fps.'),
        _Item('03', 'Fit the whole action', 'The bowler should stay fully in frame from arm horizontal until after release.'),
        _Item('04', 'Use good light', 'Bright, even light keeps 240 fps frames sharp. Avoid filming into the sun.'),
        _Item('05', 'Start and stop', 'Start recording during the run-up and stop after the follow-through. movx finds the delivery itself.'),
        SizedBox(height: 20),
        SectionHeading('What movx measures in V1', eyebrow: 'About'),
        SizedBox(height: 8),
        Text(
            'movx finds two moments in the delivery: Arm Horizontal (AH), when the bowling upper arm is level, and Ball Release (BR). '
            'It scans the whole clip with a small pose model, then measures about 150 frames around the delivery with a larger one, '
            'and a temporal model trained on labelled 240 fps deliveries picks the AH and BR frames. Elbow extension is the elbow angle at BR minus its smallest value between AH and BR, from the 2D pose.',
            style: TextStyle(color: C.ink700, height: 1.5)),
        SizedBox(height: 20),
        Text(disclaimer, style: TextStyle(fontSize: 11, color: C.ink500, height: 1.4)),
      ]);
}

class _Item extends StatelessWidget {
  const _Item(this.n, this.title, this.body);
  final String n, title, body;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper200))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 32, child: Text(n, style: const TextStyle(fontFamily: 'monospace', color: C.leather700))),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600, color: C.ink900)),
              const SizedBox(height: 2),
              Text(body, style: const TextStyle(color: C.ink700, height: 1.45, fontSize: 13)),
            ]),
          ),
        ]),
      );
}
