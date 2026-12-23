// Web: tiny Web Audio synthesiser (oscillator -> gain envelope).
import 'package:web/web.dart' as web;

web.AudioContext? _ctx;

web.AudioContext? _ac() {
  try {
    _ctx ??= web.AudioContext();
    if (_ctx!.state == 'suspended') _ctx!.resume();
    return _ctx;
  } catch (_) {
    return null;
  }
}

void tone(double freq,
    {double dur = .12, String type = 'sine', double vol = .05, double slide = 0, double delay = 0}) {
  final c = _ac();
  if (c == null) return;
  try {
    final t = c.currentTime + delay;
    final o = c.createOscillator();
    final g = c.createGain();
    o.type = type;
    o.frequency.setValueAtTime(freq, t);
    if (slide > 0) o.frequency.exponentialRampToValueAtTime(freq * slide, t + dur);
    g.gain.setValueAtTime(0, t);
    g.gain.linearRampToValueAtTime(vol, t + .012);
    g.gain.exponentialRampToValueAtTime(.0001, t + dur);
    o.connect(g);
    g.connect(c.destination);
    o.start(t);
    o.stop(t + dur + .03);
  } catch (_) {}
}

void tap() {}

void buzz() {}
