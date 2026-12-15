# HomeGuard

HomeGuard is a sensorless, AI-powered home safety inspection app built with Flutter and Firebase.

![CI](https://github.com/AmberCCCC/homeguard/actions/workflows/ci.yml/badge.svg)

## Requirements

- Flutter (stable channel), Dart SDK 3.12.2 or later
- A device or emulator (Android, Windows or Chrome)

## Setup after cloning

`lib/config/local_secrets.dart` is gitignored, but the app imports it. Create it from the template before running, or the app will not compile:

```bash
cp lib/config/local_secrets.example.dart lib/config/local_secrets.dart
flutter pub get
flutter run -d <device-id>
```

Leave `kBuiltInAiApiKey` empty to use the offline AI simulator. A live AI key can also be entered in Settings inside the app. Never commit a real key.

## Checks

These are the same checks that CI runs on every push and pull request:

```bash
flutter analyze --no-fatal-infos
flutter test
```

## Contributing

See `AGENTS.md` for project rules that apply to both human contributors and AI coding agents.
