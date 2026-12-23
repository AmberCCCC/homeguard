// Template for lib/config/local_secrets.dart, which is gitignored.
//
// Copy this file to lib/config/local_secrets.dart before running the app.
// Every value may stay empty: without an AI key the app uses the offline
// demo engine, and a key can also be entered at runtime in Settings.
// Never commit real keys.

/// Main AI key (Google AI Studio, or Anthropic if the provider says so).
const String kBuiltInAiApiKey = '';

/// Groq key, used as the backup when Gemini is busy.
const String kGroqApiKey = '';

/// Which provider kBuiltInAiApiKey belongs to.
const String kBuiltInAiProvider = '';

/// Google Apps Script web app that sends invitation emails
/// (see tool/gmail_invite_mailer.gs) and its shared secret.
const String kInviteMailerUrl = '';
const String kInviteMailerSecret = '';

/// Address of the web version, used in invitation emails.
const String kAppWebUrl = '';

/// Separate key for the public web build (see tool/build_hosting.ps1).
const String kWebHostingAiApiKey = '';
