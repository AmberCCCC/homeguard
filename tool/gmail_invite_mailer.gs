/**
 * HomeGuard AI — Family Group invitation mailer (Google Apps Script).
 *
 * Sends the invitation email from the Gmail account that deploys this
 * script. The app (lib/services/invite_mailer.dart) POSTs:
 *   { secret, to, toName, inviterName, inviterEmail, appUrl }
 * Only this fixed invitation template can be sent.
 *
 * Setup (once):
 *  1. Go to https://script.google.com with the Gmail account that should
 *     send the invitations -> New project -> paste this whole file.
 *  2. Set SECRET below to the same value as kInviteMailerSecret in
 *     lib/config/local_secrets.dart.
 *  3. Deploy -> New deployment -> type "Web app":
 *       Execute as: Me
 *       Who has access: Anyone
 *     -> Deploy -> authorise Gmail access -> copy the Web app URL.
 *  4. Put that URL in kInviteMailerUrl in lib/config/local_secrets.dart.
 */
const SECRET = 'PASTE-THE-SAME-SECRET-AS-IN-local_secrets.dart';

function doPost(e) {
  try {
    const d = JSON.parse(e.postData.contents);
    if (d.secret !== SECRET) return json_({ ok: false, error: 'Forbidden' });
    const to = String(d.to || '').trim();
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(to)) return json_({ ok: false, error: 'Invalid email' });
    const toName = clean_(d.toName) || 'there';
    const from = clean_(d.inviterName) || 'A HomeGuard AI user';
    const fromEmail = clean_(d.inviterEmail);
    const appUrl = /^https:\/\//.test(String(d.appUrl || '')) ? String(d.appUrl) : '';

    const subject = from + ' invited you to their HomeGuard AI household';
    const steps = 'Open HomeGuard AI and sign in (or register) with this email address, ' + to +
      '. The invitation will be waiting for you under Family Group — tap Accept to join, or Decline.';
    const text = 'Hi ' + toName + ',\n\n' + from + (fromEmail ? ' (' + fromEmail + ')' : '') +
      ' invited you to join their household on HomeGuard AI, so you can see its Safety Score, ' +
      'floor plan and escape route, and receive its safety alerts.\n\n' + steps +
      (appUrl ? '\n\nOpen HomeGuard AI: ' + appUrl + '/family' : '') +
      '\n\nYou only join if you accept. If you were not expecting this, you can ignore this email.';
    const html =
      '<div style="font-family:Arial,sans-serif;max-width:520px;margin:auto;background:#14161b;color:#eceef2;padding:28px;border-radius:16px">' +
      '<div style="font-size:12px;letter-spacing:2px;color:#d9b45a">HOMEGUARD AI · FAMILY GROUP</div>' +
      '<h2 style="margin:10px 0 14px;color:#eceef2">' + esc_(from) + ' invited you to their household</h2>' +
      '<p style="color:#bcc1cb;line-height:1.6">Hi ' + esc_(toName) + ',<br>' + esc_(from) +
      (fromEmail ? ' (' + esc_(fromEmail) + ')' : '') +
      ' would like you to join their home on HomeGuard AI — you will see its Safety Score, floor plan and escape route, and receive its safety alerts.</p>' +
      '<p style="color:#bcc1cb;line-height:1.6">' + esc_(steps) + '</p>' +
      (appUrl ? '<p style="margin:22px 0"><a href="' + appUrl + '/family" style="background:#d9b45a;color:#15110a;padding:12px 20px;border-radius:10px;text-decoration:none;font-weight:bold">Open HomeGuard AI</a></p>' : '') +
      '<p style="color:#8a909c;font-size:12px">You only join if you accept. If you were not expecting this, ignore this email.</p></div>';

    GmailApp.sendEmail(to, subject, text, { htmlBody: html, name: 'HomeGuard AI' });
    return json_({ ok: true });
  } catch (err) {
    return json_({ ok: false, error: String(err) });
  }
}

function doGet() {
  return json_({ ok: true, service: 'HomeGuard AI invite mailer' });
}

function clean_(s) { return String(s || '').replace(/[\r\n<>]/g, ' ').trim().slice(0, 120); }
function esc_(s) { return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;'); }
function json_(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}
