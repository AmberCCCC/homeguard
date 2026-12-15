# AGENTS.md

Guidance for AI coding agents (and humans) working in this repository.

## Project layout

- `lib/screens/` – UI screens (dashboard, inspector, floor plan, auth)
- `lib/services/` – AI vision, floor plan and Firestore services
- `lib/providers/app_state.dart` – main app state
- `lib/models/models.dart` – data models
- `test/` – unit and widget tests

## Before you run anything

`lib/config/local_secrets.dart` is gitignored. Create it first:

```bash
cp lib/config/local_secrets.example.dart lib/config/local_secrets.dart
```

Do not put a real API key in any committed file.

## Checks that must pass

```bash
flutter analyze --no-fatal-infos
flutter test
```

CI (`.github/workflows/ci.yml`) runs both on every push and pull request.

## Rules

- Keep each change small and focused; open one pull request per change.
- Add or update a test in `test/` when you change behaviour.
- Tests must not call real AI or Firebase services; use the existing fakes (for example `MockClient`).
- A human reviews and approves every pull request before merge.
