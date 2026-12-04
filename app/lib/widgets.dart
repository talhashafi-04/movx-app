import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'elbow.dart';
import 'measurement.dart';
import 'pipeline.dart';
import 'store.dart';
import 'theme.dart';

const _edges = [
  [5, 7], [7, 9], [6, 8], [8, 10], [5, 6], [5, 11], [6, 12], [11, 12],
  [11, 13], [13, 15], [12, 14], [14, 16], [0, 1], [0, 2], [1, 3], [2, 4],
];
const _bowlingArm = {6, 8, 10};
const _armEdges = {'6-8', '8-10'};
const jointNames = {6: 'Shoulder', 8: 'Elbow', 10: 'Wrist'};

/// One frame of the delivery window with the bowler's skeleton drawn over it (FR15).
/// The skeleton is drawn for the frame whose picture is on screen, so when a picture is
/// slow to load, the previous picture and its own skeleton stay up together.
class PoseFrame extends StatefulWidget {
  const PoseFrame({
    super.key,
    required this.a,
    required this.frame,
    this.skeleton = true,
    this.labels = false,
    this.tag,
    this.decodeWidth,
    this.onShown,
    this.elbow = false,
    this.crop,
  });

  /// Show only this part of the picture, in original-frame pixels (the bowler, on the result stills).
  final Rect? crop;
  final Analysis a;
  final int frame;
  final bool skeleton;
  final bool labels;
  final String Function(int shown)? tag;

  /// Decode the JPEG at this width (saves memory in the replay); null = full size.
  final int? decodeWidth;

  /// Called after [frame]'s picture is on screen.
  final ValueChanged<int>? onShown;

  /// Draw the elbow angle (arc and degrees) at the bowling elbow.
  final bool elbow;

  @override
  State<PoseFrame> createState() => _PoseFrameState();
}

class _PoseFrameState extends State<PoseFrame> {
  ImageInfo? _image;
  int? _shown;
  bool _missing = false;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  ImageProvider _provider(int f) {
    final p = widget.a.frameImage(f);
    return widget.decodeWidth == null ? p : ResizeImage(p, width: widget.decodeWidth, policy: ResizeImagePolicy.fit);
  }

  void _load() {
    final f = widget.frame;
    if (widget.a.framesDeleted) {
      // Retention deleted the picture; the skeleton is still drawn on a plain background (FR-M10-05).
      if (_shown != f || !_missing) {
        _image = null;
        _shown = f;
        _missing = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => widget.onShown?.call(f));
      }
      return;
    }
    final stream = _provider(f).resolve(createLocalImageConfiguration(context));
    if (_stream?.key == stream.key && _shown == f) return;
    if (_listener != null) _stream?.removeListener(_listener!);
    _listener = ImageStreamListener((info, _) {
      if (!mounted || widget.frame != f) return;
      setState(() {
        _image = info;
        _shown = f;
        _missing = false;
      });
      widget.onShown?.call(f);
    }, onError: (e, _) {
      // A server copy whose frames never finished uploading, or no connection: still draw the skeleton.
      if (mounted && widget.frame == f) {
        setState(() {
          _image = null;
          _missing = true;
          _shown = f;
        });
      }
    });
    _stream = stream..addListener(_listener!);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(PoseFrame old) {
    super.didUpdateWidget(old);
    if (old.frame != widget.frame || old.a != widget.a || old.decodeWidth != widget.decodeWidth) _load();
  }

  @override
  void dispose() {
    if (_listener != null) _stream?.removeListener(_listener!);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.a;
    final shown = _shown;
    final crop = widget.crop;
    final picture = _picture(a, shown);
    if (crop == null) return AspectRatio(aspectRatio: a.width / a.height, child: picture);
    return AspectRatio(
      aspectRatio: crop.width / crop.height,
      child: LayoutBuilder(builder: (context, box) {
        final k = box.maxWidth / crop.width;
        return ClipRect(
          child: Stack(children: [
            Positioned(left: -crop.left * k, top: -crop.top * k, width: a.width * k, height: a.height * k, child: picture),
          ]),
        );
      }),
    );
  }

  Widget _picture(Analysis a, int? shown) => Container(
        color: C.film,
        child: Stack(fit: StackFit.expand, children: [
          if (_image != null) RawImage(image: _image!.image, fit: BoxFit.fill),
          if (_missing && _image == null)
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(a.framesDeleted ? 'Frame deleted (retention period)' : 'Frame not available',
                    style: const TextStyle(color: C.paper200, fontSize: 12)),
              ),
            ),
          if (widget.skeleton && shown != null)
            CustomPaint(
                painter: SkeletonPainter(a.keypoints(shown), a.width.toDouble(), a.height.toDouble(), widget.labels,
                    elbow: widget.elbow)),
          if (widget.tag != null && shown != null)
            Positioned(
              left: 8,
              top: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                color: C.ink900.withValues(alpha: 0.75),
                child: Text(widget.tag!(shown), style: const TextStyle(color: C.paper50, fontSize: 12, fontFamily: 'monospace')),
              ),
            ),
        ]),
      );
}

/// A still in full screen: pinch to zoom, step frame by frame, skeleton on or off.
class FrameViewer extends StatefulWidget {
  const FrameViewer({super.key, required this.a, required this.frame, required this.title, this.onUse});
  final Analysis a;
  final int frame;
  final String title;

  /// Set when the frame can be corrected from here: "Use this frame" hands the shown frame back (UX8).
  final ValueChanged<int>? onUse;
  @override
  State<FrameViewer> createState() => _FrameViewerState();
}

class _FrameViewerState extends State<FrameViewer> {
  late int frame = widget.frame;
  bool skeleton = true, labels = false; // joint labels overlap on a full frame; one tap turns them on

  void _go(int f) => setState(() => frame = f.clamp(widget.a.windowStart, widget.a.windowEnd));

  @override
  Widget build(BuildContext context) {
    final off = frame - widget.frame;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(off == 0 ? '${widget.title} · frame $frame' : 'Frame $frame (${off > 0 ? '+' : ''}$off)',
            style: const TextStyle(color: Colors.white, fontSize: 17)),
        actions: [
          IconButton(
              tooltip: 'Skeleton',
              onPressed: () => setState(() => skeleton = !skeleton),
              icon: Icon(skeleton ? Icons.accessibility_new : Icons.accessibility_new_outlined,
                  color: skeleton ? C.joint : Colors.white54)),
          IconButton(
              tooltip: 'Joint labels',
              onPressed: () => setState(() => labels = !labels),
              icon: Icon(Icons.label_outline, color: labels ? C.joint : Colors.white54)),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: InteractiveViewer(
              maxScale: 6,
              child: Center(child: PoseFrame(a: widget.a, frame: frame, skeleton: skeleton, labels: labels, elbow: skeleton)),
            ),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(onPressed: () => _go(frame - 1), icon: const Icon(Icons.chevron_left, color: Colors.white), tooltip: 'Previous frame'),
            TextButton(
                onPressed: off == 0 ? null : () => _go(widget.frame),
                child: Text('Back to ${widget.title}', style: TextStyle(color: off == 0 ? Colors.white38 : C.joint))),
            IconButton(onPressed: () => _go(frame + 1), icon: const Icon(Icons.chevron_right, color: Colors.white), tooltip: 'Next frame'),
          ]),
          if (widget.onUse != null && off != 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: C.paper50, foregroundColor: C.ink900),
                onPressed: () {
                  widget.onUse!(frame);
                  Navigator.pop(context);
                },
                child: Text('Use frame $frame as ${widget.title}'),
              ),
            ),
          const Text('Pinch to zoom', style: TextStyle(color: Colors.white38, fontSize: 12)),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }
}

class SkeletonPainter extends CustomPainter {
  SkeletonPainter(this.k, this.w, this.h, this.labels, {this.elbow = false});
  final List<double?>? k;
  final double w, h;
  final bool labels;
  final bool elbow;
  static const minConf = 0.3;

  @override
  void paint(Canvas canvas, Size size) {
    final kp = k;
    if (kp == null) return;
    final sx = size.width / w, sy = size.height / h;
    Offset? pt(int i) {
      final x = kp[3 * i], y = kp[3 * i + 1], c = kp[3 * i + 2];
      if (x == null || y == null || c == null || c < minConf) return null;
      return Offset(x * sx, y * sy);
    }

    final body = Paint()
      ..color = C.paper50.withValues(alpha: 0.85)
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    final arm = Paint()
      ..color = C.willow
      ..strokeWidth = 3.6
      ..strokeCap = StrokeCap.round;
    for (final e in _edges) {
      final a = pt(e[0]), b = pt(e[1]);
      if (a != null && b != null) canvas.drawLine(a, b, _armEdges.contains('${e[0]}-${e[1]}') ? arm : body);
    }
    for (var i = 0; i < 17; i++) {
      final p = pt(i);
      if (p == null) continue;
      final isArm = _bowlingArm.contains(i);
      canvas.drawCircle(p, isArm ? 4.5 : 3, Paint()..color = isArm ? C.willow : C.paper50);
      if (labels && jointNames.containsKey(i)) {
        final tp = TextPainter(
          text: TextSpan(
              text: jointNames[i],
              style: const TextStyle(color: C.paper50, fontSize: 11, backgroundColor: Color(0xAA1F1A16))),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, p + const Offset(7, -7));
      }
    }
    if (elbow) _elbow(canvas, pt);
  }

  /// The angle between upper arm and forearm as an arc at the elbow, with its value.
  void _elbow(Canvas canvas, Offset? Function(int) pt) {
    final s = pt(Elbow.shoulder), e = pt(Elbow.elbow), w = pt(Elbow.wrist);
    final deg = Elbow.angle(k);
    if (s == null || e == null || w == null || deg == null) return;
    final a1 = math.atan2(s.dy - e.dy, s.dx - e.dx);
    final a2 = math.atan2(w.dy - e.dy, w.dx - e.dx);
    var sweep = a2 - a1;
    while (sweep > math.pi) {
      sweep -= 2 * math.pi;
    }
    while (sweep < -math.pi) {
      sweep += 2 * math.pi;
    }
    final r = math.min(22.0, 0.45 * math.min((s - e).distance, (w - e).distance));
    canvas.drawArc(Rect.fromCircle(center: e, radius: r), a1, sweep, true,
        Paint()..color = C.willow.withValues(alpha: 0.28));
    canvas.drawArc(
        Rect.fromCircle(center: e, radius: r),
        a1,
        sweep,
        false,
        Paint()
          ..color = C.willow
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6);
    // Label on the outside of the angle, away from both segments.
    final mid = a1 + sweep / 2 + math.pi;
    final tp = TextPainter(
      text: TextSpan(
          text: '${deg.round()}°',
          style: const TextStyle(color: C.paper50, fontSize: 12, fontWeight: FontWeight.w700, backgroundColor: Color(0xCC1F1A16))),
      textDirection: TextDirection.ltr,
    )..layout();
    final at = e + Offset(math.cos(mid), math.sin(mid)) * (r + 10);
    tp.paint(canvas, at - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(SkeletonPainter old) => old.k != k || old.labels != labels || old.elbow != elbow;
}

/// Status word with a coloured dot, shown by word and colour (not colour alone).
class StatusPill extends StatelessWidget {
  const StatusPill(this.ok, {super.key, this.good = 'Confident', this.bad = 'Check'});
  final bool ok;
  final String good, bad;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(ok ? Icons.check_circle : Icons.error_outline, size: 15, color: ok ? C.turf : C.ochre),
        const SizedBox(width: 4),
        Text(ok ? good : bad, style: TextStyle(fontSize: 13, color: ok ? C.turf : C.ochre)),
      ]);
}


/// A delivery's stored extension for list rows: "4.9°" over its verdict word (FR-M4-05). Rows without a
/// stored measurement (not measured yet) show a dash; visual-only mode shows no number to coaches.
class ExtensionTag extends StatelessWidget {
  const ExtensionTag(this.a, {super.key, this.inline = false});
  final Analysis a;

  /// One line ("14.2° · Look closer"), for rows laid out for large text.
  final bool inline;
  @override
  Widget build(BuildContext context) {
    final m = a.measurement;
    if (Store.instance.settings.visualOnly && Store.instance.account?.role != Role.admin) {
      return const SizedBox.shrink();
    }
    if (inline) {
      return Text('${m?.measured == true ? '${m!.value!.toStringAsFixed(1)}° · ' : ''}${m?.verdict.label ?? 'Not measured'}',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: m?.verdict == Verdict.lookCloser ? C.ochre : C.ink900));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
      Text(m?.measured == true ? '${m!.value!.toStringAsFixed(1)}°' : '–',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: C.ink900)),
      const SizedBox(height: 2),
      Text(m?.verdict.label ?? 'Not measured',
          style: TextStyle(fontSize: 11, color: m?.verdict == Verdict.lookCloser ? C.ochre : C.ink500)),
    ]);
  }
}

/// Grey placeholder rows while a list loads, instead of an empty gap (UX review addition).
class SkeletonRows extends StatelessWidget {
  const SkeletonRows(this.count, {super.key});
  final int count;
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading',
        child: Column(children: [
          for (var i = 0; i < count; i++)
            Container(
              height: 64,
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper300))),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                    _bar(140, 12),
                    const SizedBox(height: 8),
                    _bar(90, 10),
                  ]),
                ),
                _bar(44, 14),
              ]),
            ),
        ]),
      );

  static Widget _bar(double w, double h) =>
      Container(width: w, height: h, decoration: BoxDecoration(color: C.paper200, borderRadius: BorderRadius.circular(R.small)));
}
