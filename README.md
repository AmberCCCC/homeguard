# Home Safety Inspection System

An AI-powered, software-only app that helps Malaysian households find home hazards before they become accidents. Built with Flutter and Firebase for Android and the web. The project was formerly named HomeGuard.

**Final Year Project II** · Chang Zi Wei (B250049A) · Southern University College

**Web version:** https://fyp-project-3eac8.web.app

![CI](https://github.com/AmberCCCC/homeguard/actions/workflows/ci.yml/badge.svg)

## Main features

- **AI Safety Inspector:** finds hazards in a room photo and marks them on the photo
- **Safety Score:** fixed rules, not the AI, calculate a 0–100 score with a reason for every point lost
- **Appliance Passport:** reads the nameplate, tracks lifespan and sends maintenance reminders
- **Floor Plan & Escape Planner:** 2D and 3D floor plan, escape routes and a fire drill
- **Sound Guardian:** recognises alarms, sirens and breaking glass on the device
- **Family Group and PDF report:** shares the household with "View only" or "Can edit" access

## Built with

Flutter, Firebase (Authentication, Cloud Firestore, Hosting), Google Gemini with Groq as a backup, YAMNet (TensorFlow Lite) and Three.js

## Requirements

- Flutter (stable channel), Dart SDK 3.12.2 or later
- An Android device or emulator, or Google Chrome

## Setup after cloning

`lib/config/local_secrets.dart` is gitignored, but the app imports it. Create it from the template before running, or the app will not compile:

```bash
cp lib/config/local_secrets.example.dart lib/config/local_secrets.dart
flutter pub get
flutter run -d <device-id>
```

Every value in the template can stay empty: without an AI key, the app uses the offline demo engine. A key can also be entered in Settings inside the app. Never commit a real key.

## Tests

The 164 automated tests, which CI also runs on every push and pull request:

```bash
flutter analyze --no-fatal-infos
flutter test
```

The 71 Firestore security-rule checks, which run on the local Firebase emulator (Node.js and Java 17 needed):

```bash
cd tool/rules_test
npm install
npm test
```

## Contributing

See `AGENTS.md` for project rules that apply to both human contributors and AI coding agents.
