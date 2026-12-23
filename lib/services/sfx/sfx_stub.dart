// Non-web platforms: no synthesiser; taps use the system click sound and
// alerts a haptic pulse.
import 'package:flutter/services.dart';

void tone(double freq,
    {double dur = .12, String type = 'sine', double vol = .05, double slide = 0, double delay = 0}) {}

void tap() => SystemSound.play(SystemSoundType.click);

void buzz() => HapticFeedback.heavyImpact();
