// Sends Family Group invitation emails from the project's Gmail account,
// through a small Google Apps Script web app (tool/gmail_invite_mailer.gs)
// deployed on that Gmail account: free, no Firebase Blaze plan, and works
// from both the web and the Android app.
//
// The script only ever sends the fixed invitation template, so the URL
// can't be abused to send arbitrary mail; a shared secret keeps strangers
// from triggering it at all. Both live in lib/config/local_secrets.dart.

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:http/http.dart' as http;

import '../config/local_secrets.dart';

class InviteMailer {
  /// Never sends from automated tests (`flutter test` sets FLUTTER_TEST),
  /// so a test can't email a made-up address from the real account.
  static bool get _underTest =>
      !kIsWeb && Platform.environment['FLUTTER_TEST'] == 'true';

  static bool get configured => kInviteMailerUrl.trim().isNotEmpty && !_underTest;

  /// Emails [toEmail] an invitation from [inviterName]. Returns null on
  /// success, else why it wasn't sent.
  static Future<String?> sendInvitation({
    required String toEmail,
    required String toName,
    required String inviterName,
    required String inviterEmail,
  }) async {
    if (!configured) return 'Invitation emails are not set up yet (no Gmail mailer URL).';
    try {
      // text/plain keeps this a "simple" request, so browsers send it to
      // Apps Script without a CORS preflight it can't answer.
      var res = await http
          .post(
            Uri.parse(kInviteMailerUrl.trim()),
            headers: {'Content-Type': 'text/plain;charset=utf-8'},
            body: jsonEncode({
              'secret': kInviteMailerSecret,
              'to': toEmail,
              'toName': toName,
              'inviterName': inviterName,
              'inviterEmail': inviterEmail,
              'appUrl': kAppWebUrl,
            }),
          )
          .timeout(const Duration(seconds: 25));
      // Apps Script runs the script, then answers with a redirect to the
      // result. Browsers follow it; dart:io doesn't for POST, so fetch it.
      final location = res.headers['location'];
      if (res.statusCode >= 300 && res.statusCode < 400 && location != null) {
        res = await http.get(Uri.parse(location)).timeout(const Duration(seconds: 25));
      }
      if (res.statusCode >= 400) return 'Mail server answered ${res.statusCode}.';
      try {
        final data = jsonDecode(res.body);
        if (data is Map && data['ok'] == true) return null;
        if (data is Map && data['error'] != null) return '${data['error']}';
      } catch (_) {}
      return 'Unexpected answer from the mail server.';
    } catch (e) {
      return 'Could not reach the mail server: $e';
    }
  }
}
