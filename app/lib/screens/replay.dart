import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../pipeline.dart';
import '../theme.dart';
import '../widgets.dart';

/// Frame-accurate replay of the delivery window with the skeleton (FR15, FR16, FR17).
/// Plays the saved frames, so stepping lands on exact frames with no seeking.
class ReplayScreen extends StatefulWidget {
  const ReplayScreen({super.key, required this.analysis, required this.ah, required this.br});
  final Analysis analysis;
  final int ah, br;
  @override
  State<ReplayScreen> createState() => _ReplayScreenState();
}

class _ReplayScreenState extends State<ReplayScreen> {
  Analysis get a => widget.analysis;
  late int frame = widget.ah;
  bool skeleton = true, labels = false;
  Timer? timer;
  int shown = -1; // last frame whose picture is on screen
  int fps = 30; // display rate: 30 = 8x slower than real time for 240 fps footage

  void _play() {
    if (timer != null) {
      timer!.cancel();
      setState(() => timer = null);
      return;
    }
    if (frame >= a.windowEnd) frame = a.windowStart;
    timer = Timer.periodic(Duration(milliseconds: 1000 ~/ fps), (_) {
      if (frame >= a.windowEnd) {
        timer?.cancel();
        setState(() => timer = null);
      } else if (shown == frame) {
        // Only move on once the current picture is up, so a slow phone plays slower instead of
        // letting the skeleton and timeline run ahead of the video.
        setState(() => frame++);
        if (frame % 10 == 0) _warm();
      }
    });
    setState(() {});
  }

  void _go(int f) {
    setState(() => frame = f.clamp(a.windowStart, a.windowEnd));
    _warm();
  }

  @override
  void initState() {
    super.initState();
    // Decode about 30 frames ahead of the playhead (and a few behind) instead of the whole window, so
    // low-end phones aren't pushed for memory (UX code review). Frames are decoded at screen width.
    WidgetsBinding.instance.addPostFrameCallback((_) => _warm());
  }

  final _warmed = <int>{};

  void _warm() {
    if (!mounted) return;
    final from = math.max(a.windowStart, frame - 8), to = math.min(a.windowEnd, frame + 30);
    for (var f = from; f <= to; f++) {
      if (!a.framesDeleted && _warmed.add(f)) precacheImage(ResizeImage(a.frameImage(f), width: _decodeWidth, policy: ResizeImagePolicy.fit), context);
    }
    _warmed.removeWhere((f) => f < from || f > to);
  }

  int get _decodeWidth {
    final v = WidgetsBinding.instance.platformDispatcher.views.first;
    return (v.physicalSize.width).round().clamp(320, 1280);
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mark = frame == widget.ah ? ' · AH' : (frame == widget.br ? ' · BR' : '');
    return Scaffold(
      // Two icon toggles instead of a settings list, and the video edge to edge (UX remove list).
      appBar: AppBar(title: const Text('Replay'), actions: [
        IconButton(
            tooltip: skeleton ? 'Hide skeleton' : 'Show skeleton',
            onPressed: () => setState(() => skeleton = !skeleton),
            icon: Icon(Icons.accessibility_new, color: skeleton ? C.joint : C.ink300)),
        IconButton(
            tooltip: labels ? 'Hide joint labels' : 'Show joint labels',
            onPressed: () => setState(() => labels = !labels),
            icon: Icon(Icons.label_outline, color: labels ? C.joint : C.ink300)),
      ]),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        PoseFrame(
            a: a,
            frame: frame,
            skeleton: skeleton,
            labels: labels,
            elbow: skeleton,
            crop: _crop,
            decodeWidth: _decodeWidth,
            onShown: (f) => shown = f,
            tag: (f) => 'Frame $f${f == widget.ah ? ' · AH' : (f == widget.br ? ' · BR' : '')}'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              label: 'Timeline, frame $frame of ${a.windowStart} to ${a.windowEnd}$mark',
              slider: true,
              child: _Timeline(start: a.windowStart, end: a.windowEnd, frame: frame, ah: widget.ah, br: widget.br, onScrub: _go),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(onPressed: () => _go(frame - 10), icon: const Icon(Icons.keyboard_double_arrow_left), tooltip: '10 frames back'),
              IconButton(onPressed: () => _go(frame - 1), icon: const Icon(Icons.chevron_left), tooltip: 'Previous frame'),
              IconButton.filled(
                  onPressed: _play,
                  tooltip: timer == null ? 'Play' : 'Pause',
                  icon: Icon(timer == null ? Icons.play_arrow : Icons.pause),
                  style: IconButton.styleFrom(backgroundColor: C.leather700)),
              IconButton(onPressed: () => _go(frame + 1), icon: const Icon(Icons.chevron_right), tooltip: 'Next frame'),
              IconButton(onPressed: () => _go(frame + 10), icon: const Icon(Icons.keyboard_double_arrow_right), tooltip: '10 frames on'),
            ]),
            Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              ActionChip(label: const Text('Jump to AH'), onPressed: () => _go(widget.ah)),
              ActionChip(label: const Text('Jump to BR'), onPressed: () => _go(widget.br)),
              SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [ButtonSegment(value: 30, label: Text('1/8')), ButtonSegment(value: 10, label: Text('1/24'))],
                selected: {fps},
                onSelectionChanged: (v) => setState(() => fps = v.first),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }

  late final Rect? _crop = a.bowlerBox();
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.start, required this.end, required this.frame, this.ah, this.br, required this.onScrub});
  final int start, end, frame;
  final int? ah, br;
  final ValueChanged<int> onScrub;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        double x(int f) => (f - start) / (end - start) * c.maxWidth;
        void scrub(Offset p) => onScrub(start + (p.dx / c.maxWidth * (end - start)).round());
        return GestureDetector(
          onTapDown: (d) => scrub(d.localPosition),
          onHorizontalDragUpdate: (d) => scrub(d.localPosition),
          child: SizedBox(
            height: 44,
            child: Stack(clipBehavior: Clip.none, children: [
              Positioned(left: 0, right: 0, top: 26, child: Container(height: 4, color: C.paper200)),
              Positioned(left: 0, width: x(frame), top: 26, child: Container(height: 4, color: C.leather700)),
              for (final m in [if (ah != null) ('AH', ah!), if (br != null) ('BR', br!)])
                Positioned(
                  left: x(m.$2) - 12,
                  top: 0,
                  child: Column(children: [
                    Text(m.$1, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: C.ochre)),
                    Container(width: 2, height: 22, color: C.ochre),
                  ]),
                ),
              Positioned(
                left: x(frame) - 7,
                top: 21,
                child: Container(width: 14, height: 14, decoration: const BoxDecoration(color: C.leather700, shape: BoxShape.circle)),
              ),
            ]),
          ),
        );
      });
}
