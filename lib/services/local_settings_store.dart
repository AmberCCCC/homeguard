// Device-local settings that are deliberately NOT part of the Firestore
// data model: the optional AI vision API key (Claude or Gemini, Section
// 2.3.3) is a per-device developer/demo preference, not household data,
// so it stays in SharedPreferences rather than being written to Cloud
// Firestore.

import 'package:shared_preferences/shared_preferences.dart';

class LocalSettingsStore {
  // Name kept from when only Claude keys were supported, so keys saved
  // by earlier builds still load.
  static const _kAiApiKey = 'hg_claude_api_key';

  SharedPreferences? _prefs;
  Future<SharedPreferences> get _p async =>
      _prefs ??= await SharedPreferences.getInstance();

  Future<String?> loadAiApiKey() async => (await _p).getString(_kAiApiKey);

  Future<void> saveAiApiKey(String? key) async {
    final p = await _p;
    if (key == null || key.isEmpty) {
      await p.remove(_kAiApiKey);
    } else {
      await p.setString(_kAiApiKey, key);
    }
  }
}
