/// Why the app declined to measure a clip (FR-M5-05). The phone sends the code with its own reason and fix;
/// this catalogue adds the short label used in counts and one re-recording tip, so every screen words a
/// reason the same way.
class Reason {
  const Reason(this.label, this.tip);
  final String label, tip;

  static const _all = {
    'cant_open': Reason("Video can't be opened", 'Record in the phone camera app and pick the clip from the gallery.'),
    'low_capture_fps': Reason('Frame rate too low', 'Switch the camera to Slow-mo at 240 fps before recording.'),
    'not_slow_motion': Reason('Not slow motion', 'Switch the camera to Slow-mo at 240 fps before recording.'),
    'too_short': Reason('Clip too short', 'Start recording during the run-up and stop after the follow-through.'),
    'no_bowler': Reason('No bowler found', 'Stand side-on, 10 to 15 m away, with the whole bowler in frame.'),
    'no_delivery': Reason('No delivery found', 'Keep the bowling arm in view from the last stride to release.'),
    'bowler_lost': Reason('Bowler lost mid-delivery', 'Hold the phone still on a tripod and keep the crease in the middle.'),
    'arm_not_visible': Reason('Bowling arm not visible', 'Film from the bowling-arm side, in good light, without the body hiding the arm.'),
    'failed': Reason('App error', 'This is a bug, not your clip. Copy the details for the team.'),
  };

  static Reason of(String? code) => _all[code] ?? const Reason('Other', 'Record the delivery again side-on at 240 fps.');
  static String labelOf(String? code) => of(code).label;
}
