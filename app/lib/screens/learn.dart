import 'package:flutter/material.dart';

import '../theme.dart';

/// How to film a delivery, and what movx measures. Opened from Home and Analyze.
class LearnScreen extends StatelessWidget {
  const LearnScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('How to film')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: const [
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
        SectionHeading('What movx measures', eyebrow: 'About'),
        SizedBox(height: 8),
        Text(
            'movx finds two moments in each delivery: when the bowling arm is level with the shoulder (AH) and when the ball '
            'is released (BR). It measures how much the elbow straightens between them; a 2D estimate above 15° is worth a '
            'closer look, not a ruling.',
            style: TextStyle(color: C.ink700, height: 1.5)),
      ]));
}

class _Item extends StatelessWidget {
  const _Item(this.n, this.title, this.body);
  final String n, title, body;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper200))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Grows with the text size, so "01" never runs into the title at 2x (UX check of 1.16).
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Text(n, style: const TextStyle(fontFamily: 'monospace', color: C.leather700)),
          ),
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
