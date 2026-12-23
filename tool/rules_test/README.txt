Firestore security rules test (71 checks: private profiles, view-only family
members, owner-only edits). Runs on the local Firestore emulator, never on
the live database.

  cd tool/rules_test
  npm install
  npm test

firebase-tools 13 is used because it runs on Java 17.

firebase.json here only starts the emulator: test.mjs loads ../../firestore.rules
itself (firebase-tools 13 refuses a rules path outside this folder).
