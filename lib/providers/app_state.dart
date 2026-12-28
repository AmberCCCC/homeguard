// AppState is the single ChangeNotifier every screen talks to. It owns
// the in-memory copy of the signed-in household's data, mirrors every
// mutation to Cloud Firestore, and wires together the pluggable AI Vision
// and Sound Guardian services described in Sections 2.3.3 / 2.3.4. No
// screen in lib/screens talks to Firebase directly -- that keeps the
// backend substitution described in those service files a one-place
// change, and it's what makes AppState itself unit-testable by injecting
// fakes for FirebaseAuth/FirestoreService.
//
// Photos are encoded to base64 and stored directly on their Firestore
// document (see the note at the top of lib/models/models.dart) rather
// than uploaded to Cloud Storage, since Storage now requires the paid
// Blaze billing plan and Firestore's free Spark tier already covers this
// app's needs.

import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../config/local_secrets.dart';
import '../models/models.dart';
import '../services/ai_vision_service.dart';
import '../services/escape_route_service.dart';
import '../services/firestore_service.dart';
import '../services/floor_plan_service.dart';
import '../services/fallback_vision_service.dart';
import '../services/gemini_vision_service.dart';
import '../services/groq_vision_service.dart';
import '../services/local_settings_store.dart';
import '../services/safety_scoring_service.dart';
import '../services/sound_guardian_service.dart';
import '../services/sound/background_listening.dart';
import '../services/alert_notifications.dart';
import '../services/invite_mailer.dart';

const _uuid = Uuid();

/// One entry in the household switcher (Section 1.3 / Use Case 4.3.15):
/// the account's own household, or one it's a view-access member of.
/// The live AI (Gemini / Claude) couldn't analyse a photo; [message]
/// says why (invalid key, rate limit, no network, ...).
class AiAnalysisException implements Exception {
  final String message;
  AiAnalysisException(this.message);
  @override
  String toString() => message;
}

class HouseholdOption {
  final String householdId;
  final String label;
  final bool isOwn;
  HouseholdOption({required this.householdId, required this.label, required this.isOwn});
}

class AppState extends ChangeNotifier {
  final FirebaseAuth _auth;
  final FirestoreService _db;
  final LocalSettingsStore _settings = LocalSettingsStore();
  final SoundGuardianService soundGuardianService;

  /// HTTP client for the live AI services; tests pass a fake one.
  final http.Client? _aiHttpClient;

  AppState({
    FirebaseAuth? auth,
    FirestoreService? firestoreService,
    @visibleForTesting this._aiHttpClient,
    @visibleForTesting
    this._builtInAiKey = kBuiltInAiProvider == 'groq' ? kGroqApiKey : kBuiltInAiApiKey,
    @visibleForTesting this._backupGroqKey = kGroqApiKey,
    @visibleForTesting SoundGuardianService? soundGuardian,
  })  : soundGuardianService = soundGuardian ?? LiveSoundGuardianService(),
        _auth = auth ?? FirebaseAuth.instance,
        _db = firestoreService ?? FirestoreService();

  bool _loading = true;
  bool get loading => _loading;

  HgUser? currentUser;
  bool get isLoggedIn => currentUser != null;

  /// Small cache of user profiles relevant to the current household (the
  /// Homeowner + every linked Family Member), warmed in
  /// [_loadHouseholdData] so [userById] can stay synchronous for the UI.
  final Map<String, HgUser> _userCache = {};

  FamilyGroup? _group;
  List<FamilyGroupMember> _members = [];

  /// Which household's data is currently loaded/displayed. Null means
  /// "my own" -- see [householdId] and [switchHousehold]. Every account
  /// permanently owns its own household (Section 1.3, Scope); joining
  /// another household's Family Group only grants VIEW access to it via
  /// this switch, it never replaces your own.
  String? _activeHouseholdId;
  List<String> _joinedHouseholdIds = [];
  List<FloorPlan> _floorPlans = [];
  List<Room> _rooms = [];
  List<EscapePlan> _escapePlans = [];
  List<Inspection> _inspections = [];
  List<Hazard> _hazards = [];
  List<SafetyScoreRecord> _scores = [];
  List<Appliance> _appliances = [];
  List<Reminder> _reminders = [];
  List<HgAlert> _alerts = [];

  /// The live AI vision API key from Settings: an Anthropic key
  /// ('sk-ant-...') selects Claude Vision, a Groq key ('gsk_...') selects
  /// Groq, any other key (a Google AI Studio key) selects Gemini.
  String? _aiApiKey;

  /// The key actually used: the one entered in Settings, otherwise this
  /// machine's built-in key (lib/config/local_secrets.dart), if any.
  String? get _effectiveAiKey => (_aiApiKey?.isNotEmpty ?? false)
      ? _aiApiKey
      : (_builtInAiKey.isEmpty ? null : _builtInAiKey);

  final String _builtInAiKey;

  bool get hasLiveAiKey => _effectiveAiKey != null;

  /// True when no key was entered in Settings and the built-in one is used.
  bool get usingBuiltInAiKey =>
      hasLiveAiKey && !(_aiApiKey?.isNotEmpty ?? false);

  /// 'claude', 'groq', 'gemini', or null when running the offline engine.
  String? get liveAiProvider {
    if (!hasLiveAiKey) return null;
    final key = _effectiveAiKey!;
    if (key.startsWith('sk-ant-')) return 'claude';
    if (key.startsWith('gsk_')) return 'groq';
    return 'gemini';
  }

  String get liveAiProviderName => aiEngineName(liveAiProvider);

  AIVisionService get aiVisionService => switch (liveAiProvider) {
        'claude' => ClaudeVisionService(_effectiveAiKey!, client: _aiHttpClient),
        // Gemini's free tier is often busy: with a Groq key available,
        // Groq answers whenever Gemini can't.
        'gemini' => _backupGroqKey.isEmpty
            ? GeminiVisionService(_effectiveAiKey!, client: _aiHttpClient)
            : FallbackVisionService(
                GeminiVisionService(_effectiveAiKey!, client: _aiHttpClient),
                GroqVisionService(_backupGroqKey, client: _aiHttpClient),
              ),
        'groq' => GroqVisionService(_effectiveAiKey!, client: _aiHttpClient),
        _ => MockAIVisionService(),
      };

  /// Groq key used as Gemini's backup (lib/config/local_secrets.dart).
  final String _backupGroqKey;

  bool soundGuardianEnabled = false;

  // ---------------------------------------------------------------- init
  Future<void> bootstrap() async {
    _aiApiKey = await _settings.loadAiApiKey();

    final fbUser = _auth.currentUser;
    if (fbUser != null) {
      final profile = await _db.loadUser(fbUser.uid);
      if (profile != null) {
        currentUser = profile;
        _userCache[profile.userId] = profile;
        await Future.wait(
            [_loadHouseholdData(), _loadFamilyGroupFor(ownHouseholdId), _loadMyMemberships()]);
      } else {
        // A Firebase Auth session exists but its Firestore profile
        // document is missing (e.g. deleted directly in the console) --
        // sign out rather than leave the app in a half-authenticated state.
        await _auth.signOut();
      }
    }
    _loading = false;
    notifyListeners();
  }

  bool _emailVerified = false;

  /// Whether this account has confirmed its email by clicking the link
  /// Firebase sent. Needed before it can see or accept Family invitations.
  bool get emailVerified => _emailVerified;

  bool _readEmailVerified() {
    try {
      return _auth.currentUser?.emailVerified ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Sends (again) the link that confirms this account's email.
  Future<String?> sendVerificationEmail() async {
    try {
      await _auth.currentUser?.sendEmailVerification();
      return null;
    } on FirebaseAuthException catch (e) {
      return _authErrorMessage(e);
    } catch (e) {
      return 'Could not send the email: $e';
    }
  }

  /// After the user clicked the link: refreshes the sign-in so the server
  /// sees the verified email too, then loads any invitations. True once
  /// verified.
  Future<bool> refreshEmailVerified() async {
    final u = _auth.currentUser;
    if (u == null) return false;
    try {
      await u.reload();
      await _auth.currentUser?.getIdToken(true);
    } catch (_) {}
    _emailVerified = _readEmailVerified();
    if (_emailVerified) {
      await _invitesSub?.cancel();
      _invitesSub = null;
      await _loadMyInvites();
    }
    notifyListeners();
    return _emailVerified;
  }

  /// The account's own, permanent household -- never changed by joining
  /// someone else's Family Group. Family Group management (invite/
  /// remove/view "Household Members") always acts on this, regardless
  /// of which household [householdId] below is currently switched to.
  String get ownHouseholdId => currentUser?.userId ?? '';

  /// Which household's data is currently loaded into every screen
  /// (floor plan, appliances, inspections, alerts, ...): the account's
  /// own household by default, or another household it's a view-access
  /// member of after [switchHousehold].
  String get householdId => _activeHouseholdId ?? ownHouseholdId;

  /// True in your own household, and in a household you joined whose owner
  /// gave you edit rights; otherwise you can only view it (the same rule
  /// firestore.rules enforces on the server).
  bool get canEditHousehold {
    if (householdId == ownHouseholdId) return true;
    final me = currentUser?.userId;
    return _members.any((m) => m.userId == me && !m.isPending && m.canEdit);
  }

  void _requireOwner() {
    if (!canEditHousehold) throw const ViewOnlyHouseholdException();
  }

  /// A profile this account may not read (see firestore.rules) is null.
  Future<HgUser?> _tryLoadUser(String userId) async {
    try {
      return await _db.loadUser(userId);
    } catch (_) {
      return null;
    }
  }

  /// Every household this account can switch to: its own, plus any it
  /// has joined via an accepted Family Group invite.
  List<HouseholdOption> get availableHouseholds {
    final options = [
      HouseholdOption(householdId: ownHouseholdId, label: 'My Household', isOwn: true),
    ];
    for (final hid in _joinedHouseholdIds) {
      final owner = _userCache[hid];
      options.add(HouseholdOption(
        householdId: hid,
        label: owner != null ? "${owner.name}'s Household" : 'Shared Household',
        isOwn: false,
      ));
    }
    return options;
  }

  Future<void> switchHousehold(String targetHouseholdId) async {
    if (targetHouseholdId == householdId) return;
    _activeHouseholdId = targetHouseholdId == ownHouseholdId ? null : targetHouseholdId;
    // Family Group display follows whichever household is now active
    // (so viewing another household shows ITS members, not your own),
    // while invite/remove stay gated to your own household in the UI.
    await Future.wait([_loadHouseholdData(), _loadFamilyGroupFor(householdId)]);
    notifyListeners();
  }

  Future<void> _loadHouseholdData() async {
    final hid = householdId;
    final results = await Future.wait([
      _db.loadFloorPlans(hid),
      _db.loadRooms(hid),
      _db.loadEscapePlans(hid),
      _db.loadInspections(hid),
      _db.loadHazards(hid),
      _db.loadSafetyScores(hid),
      _db.loadAppliances(hid),
      _db.loadReminders(hid),
      _db.loadAlerts(hid),
    ]);
    _floorPlans = results[0] as List<FloorPlan>;
    _rooms = results[1] as List<Room>;
    _escapePlans = results[2] as List<EscapePlan>;
    _inspections = results[3] as List<Inspection>;
    _hazards = results[4] as List<Hazard>;
    _scores = results[5] as List<SafetyScoreRecord>;
    _appliances = results[6] as List<Appliance>;
    _reminders = results[7] as List<Reminder>;
    _alerts = results[8] as List<HgAlert>;
    AlertNotifications.markSeen(_alerts.map((a) => a.alertId));
    _startLiveSync(hid);
  }

  /// Adds [items] to [list], replacing any with the same id. With live
  /// sync on, a saved document can already be in the list (Firestore
  /// reports local writes straight away), so a plain add would duplicate it.
  static void _upsert<T>(List<T> list, Iterable<T> items, String Function(T) id) {
    for (final item in items) {
      final key = id(item);
      list.removeWhere((x) => id(x) == key);
      list.add(item);
    }
  }

  // ------------------------------------------------------------ live sync
  final _syncSubs = <StreamSubscription<Object?>>[];
  StreamSubscription<Object?>? _membersSub;
  String? _syncedHousehold;

  /// Keeps this device in step with every other device signed in to the
  /// same household (e.g. the phone and the computer): any inspection,
  /// hazard, appliance, reminder, alert, floor plan or escape plan saved
  /// anywhere shows up here within a moment, without reloading.
  void _startLiveSync(String hid) {
    if (_syncedHousehold == hid && _syncSubs.isNotEmpty) return;
    // Only the household-data listeners: the Family Group roster has its
    // own (_watchMembers), started by _loadFamilyGroupFor. Stopping it here
    // too cut it off whenever the household data finished loading after the
    // roster watch had started, so an owner never saw a member join.
    _stopDataSync();
    _syncedHousehold = hid;
    void watch<T>(String collection, T Function(Map<String, dynamic>) parse,
        void Function(List<T>) apply) {
      try {
        _syncSubs.add(_db.watchHousehold(collection, hid).listen((docs) {
          if (_syncedHousehold != hid) return;
          final items = <T>[];
          for (final d in docs) {
            try {
              items.add(parse(d));
            } catch (e) {
              debugPrint('Live sync: skipped a malformed $collection document: $e');
            }
          }
          apply(items);
          notifyListeners();
        }, onError: (Object e) {
          debugPrint('Live sync ($collection) stopped: $e');
          if ('$e'.contains('permission-denied')) _lostAccessTo(hid);
        }));
      } catch (_) {
        // No live updates available (e.g. a test double): the one-off load
        // above still applies.
      }
    }

    watch('floorPlans', FloorPlan.fromJson, (v) => _floorPlans = v);
    watch('rooms', Room.fromJson, (v) => _rooms = v);
    watch('escapePlans', EscapePlan.fromJson, (v) => _escapePlans = v);
    watch('inspections', Inspection.fromJson, (v) => _inspections = v);
    watch('hazards', Hazard.fromJson, (v) => _hazards = v);
    watch('safetyScores', SafetyScoreRecord.fromJson, (v) => _scores = v);
    watch('appliances', Appliance.fromJson, (v) => _appliances = v);
    watch('reminders', Reminder.fromJson, (v) => _reminders = v);
    watch('alerts', HgAlert.fromJson, (v) {
      _alerts = v;
      _popNewAlerts();
    });
  }

  /// Pops up (Android heads-up notification) every new unread alert, once:
  /// from this device or arriving from another one.
  void _popNewAlerts() {
    final now = DateTime.now();
    for (final a in _alerts) {
      if (a.read || now.difference(a.timestamp).inMinutes > 10) continue;
      final title = a.source == 'Sound Guardian'
          ? 'Sound Guardian: ${a.message.split(' detected').first} detected'
          : a.source;
      AlertNotifications.alert(a.alertId, title, a.message);
    }
  }

  void _stopDataSync() {
    for (final s in _syncSubs) {
      s.cancel();
    }
    _syncSubs.clear();
    _syncedHousehold = null;
  }

  /// Everything, roster included (sign-out, account deletion).
  void _stopLiveSync() {
    _stopDataSync();
    _membersSub?.cancel();
    _membersSub = null;
  }

  /// A one-off message for the user (shown as a snackbar by the app shell).
  String? notice;
  void clearNotice() => notice = null;

  /// The owner removed this account from a household it was viewing: the
  /// server now refuses its data. Say so and go back to your own home,
  /// rather than leave stale data on screen.
  Future<void> _lostAccessTo(String hid) async {
    if (hid == ownHouseholdId || householdId != hid) return;
    final owner = _userCache[hid]?.name;
    _joinedHouseholdIds = [..._joinedHouseholdIds]..remove(hid);
    notice = 'You no longer have access to ${owner == null ? 'that household' : '$owner’s household'} '
        '— the owner removed you. You’re back in your own home.';
    try {
      await switchHousehold(ownHouseholdId);
    } catch (_) {
      notifyListeners();
    }
  }

  /// Family Group roster changes (an invite accepted on another device...).
  void _watchMembers(String groupId, String hid) {
    _membersSub?.cancel();
    _membersSub = null;
    try {
      var first = true;
      _membersSub = _db.watchFamilyMembers(groupId).listen((_) async {
        if (first) {
          first = false; // already loaded
          return;
        }
        if (householdId != hid) return;
        await _loadFamilyGroupFor(hid, watch: false);
        notifyListeners();
      }, onError: (Object e) {
        debugPrint('Live sync (family) stopped: $e');
        if ('$e'.contains('permission-denied')) _lostAccessTo(hid);
      });
    } catch (_) {}
  }

  /// The Family Group *display* (owner + member roster) follows
  /// whichever household [hid] is passed in -- your own at login, or
  /// whatever's currently active after [switchHousehold], so viewing
  /// another household shows ITS members. Management stays safe because
  /// FamilyGroupScreen only shows the invite/remove controls when
  /// [householdId] == [ownHouseholdId]; the Firestore rules enforce the
  /// same thing server-side regardless of what the UI shows.
  Future<void> _loadFamilyGroupFor(String hid, {bool watch = true}) async {
    _group = await _db.loadFamilyGroupByOwner(hid);
    if (_group != null && watch) _watchMembers(_group!.groupId, hid);
    if (_group != null) {
      _members = await _db.loadFamilyMembers(_group!.groupId);
      final owner = _userCache[hid] ?? await _tryLoadUser(hid);
      if (owner != null) _userCache[owner.userId] = owner;
      for (final m in _members) {
        final uid = m.userId;
        // Profiles are private (firestore.rules): the owner may read its
        // members', but members can't read each other's, so the roster
        // falls back to the name and email on the invitation.
        if (uid != null && !_userCache.containsKey(uid) && hid == ownHouseholdId) {
          final u = await _tryLoadUser(uid);
          if (u != null) _userCache[u.userId] = u;
        }
        // Self-heals the householdAccess rule doc for any member who
        // joined before that bookkeeping existed, or was otherwise
        // missed -- cheap no-op when it's already there. Only the
        // household's own owner may write that doc (firestore.rules),
        // so this only runs while looking at your own household.
        if (uid != null && m.isPending == false && hid == ownHouseholdId) {
          await _db.grantHouseholdAccess(hid, uid, memberId: m.memberId, canEdit: m.canEdit);
        }
      }
    } else {
      _members = [];
    }
  }

  /// Other households this account has been granted view access to by
  /// joining their owner's Family Group (see [availableHouseholds]).
  // ------------------------------------------------ invitations for me
  /// Family Group invitations sent to this account's email, waiting for
  /// it to accept or decline, with who sent them.
  List<({FamilyGroupMember member, String fromName, String fromEmail})> invitesForMe = [];
  StreamSubscription<Object?>? _invitesSub;

  Future<void> _loadMyInvites() async {
    final email = currentUser?.email.trim().toLowerCase();
    if (email == null || email.isEmpty) return;
    // Invitations go by email, so only a verified address may see or
    // accept them (firestore.rules); otherwise anyone could register with
    // someone else's email and take their invitation.
    _emailVerified = _readEmailVerified();
    if (!_emailVerified) {
      invitesForMe = [];
      return;
    }
    try {
      await _setInvites(await _db.findPendingInvites(email));
    } catch (_) {
      invitesForMe = [];
    }
    if (_invitesSub != null) return;
    try {
      _invitesSub = _db.watchPendingInvites(email).listen((list) async {
        await _setInvites(list);
        notifyListeners();
      }, onError: (Object e) => debugPrint('Live sync (invitations) stopped: $e'));
    } catch (_) {}
  }

  Future<void> _setInvites(List<FamilyGroupMember> list) async {
    final out = <({FamilyGroupMember member, String fromName, String fromEmail})>[];
    for (final m in list) {
      final group = await _db.loadFamilyGroupById(m.groupId);
      if (group == null || group.ownerId == currentUser?.userId) continue;
      // The inviter's name/email travel on the invitation itself; the
      // owner's profile stays private until the invitation is accepted.
      final owner = _userCache[group.ownerId];
      final fromName = m.invitedByName ?? owner?.name ?? 'Someone';
      out.add((member: m, fromName: fromName, fromEmail: m.invitedByEmail ?? owner?.email ?? ''));
      AlertNotifications.invitation(m.memberId, fromName);
    }
    invitesForMe = out;
  }

  /// Joins the inviting household (view access) -- only ever by the
  /// invited user's own choice.
  Future<String?> acceptInvite(String memberId) async {
    final user = currentUser;
    final inv = invitesForMe.where((i) => i.member.memberId == memberId).firstOrNull;
    if (user == null || inv == null) return 'This invitation is no longer available.';
    try {
      final group = await _db.loadFamilyGroupById(inv.member.groupId);
      if (group == null) return 'This household no longer exists.';
      // The rules check that the sign-in token says the email is verified;
      // refresh it in case it was verified after this session began.
      await _auth.currentUser?.getIdToken(true);
      // Only these two fields change, and the in-memory invitation is
      // left alone until the write has succeeded.
      await _db.updateFamilyMember(memberId, {'userId': user.userId, 'isPending': false});
      inv.member
        ..userId = user.userId
        ..isPending = false;
      // The access record must carry exactly the permission the owner set,
      // so read it fresh (the owner may have changed it after the
      // invitation was loaded). If this write still fails the member has
      // joined anyway: the owner's app writes the record the next time it
      // opens the household (see _loadFamilyGroupFor).
      try {
        final fresh = await _db.loadFamilyMember(memberId);
        await _db.grantHouseholdAccess(group.ownerId, user.userId,
            memberId: memberId, canEdit: fresh?.canEdit ?? inv.member.canEdit);
      } catch (e) {
        debugPrint('acceptInvite: access record not written yet: $e');
      }
      invitesForMe = [...invitesForMe]..removeWhere((i) => i.member.memberId == memberId);
      await _loadMyMemberships();
      notifyListeners();
      return null;
    } catch (e) {
      return 'Could not accept the invitation: $e';
    }
  }

  Future<String?> declineInvite(String memberId) async {
    try {
      await _db.deleteFamilyMember(memberId);
      invitesForMe = [...invitesForMe]..removeWhere((i) => i.member.memberId == memberId);
      notifyListeners();
      return null;
    } catch (e) {
      return 'Could not decline the invitation: $e';
    }
  }

  Future<void> _loadMyMemberships() async {
    final uid = currentUser?.userId;
    if (uid == null) return;
    await _loadMyInvites();
    _joinedHouseholdIds = await _db.loadJoinedHouseholdIds(uid);
    for (final hid in _joinedHouseholdIds) {
      if (!_userCache.containsKey(hid)) {
        final owner = await _tryLoadUser(hid);
        if (owner != null) _userCache[owner.userId] = owner;
      }
    }
  }

  void _clearHouseholdData() {
    _stopLiveSync();
    _invitesSub?.cancel();
    _invitesSub = null;
    invitesForMe = [];
    _group = null;
    _members = [];
    _activeHouseholdId = null;
    _joinedHouseholdIds = [];
    _floorPlans = [];
    _rooms = [];
    _escapePlans = [];
    _inspections = [];
    _hazards = [];
    _scores = [];
    _appliances = [];
    _reminders = [];
    _alerts = [];
    _userCache.clear();
  }

  // -------------------------------------------------------------- Auth
  Future<String?> register({
    required String name,
    required String email,
    required String password,
  }) async {
    final normalisedEmail = email.trim().toLowerCase();
    if (name.trim().isEmpty) return 'Please enter your full name.';
    if (!normalisedEmail.contains('@')) return 'Please enter a valid email.';
    if (password.length < 6) {
      return 'Password must be at least 6 characters.';
    }

    UserCredential credential;
    try {
      credential = await _auth.createUserWithEmailAndPassword(
        email: normalisedEmail,
        password: password,
      );
    } on FirebaseAuthException catch (e) {
      if (e.code == 'email-already-in-use') {
        // Could be a genuine duplicate signup, OR an orphaned Auth account
        // left behind by an earlier registration attempt whose Firestore
        // profile write failed (e.g. before Firestore rules were deployed)
        // -- the Auth account exists, but no users/{uid} document does.
        // If these exact credentials sign in and there's still no
        // profile, finish the registration instead of permanently
        // blocking this email.
        try {
          final existing = await _auth.signInWithEmailAndPassword(
            email: normalisedEmail,
            password: password,
          );
          final hasProfile = await _db.loadUser(existing.user!.uid) != null;
          if (hasProfile) {
            await _auth.signOut();
            return 'An account with this email already exists.';
          }
          credential = existing; // fall through and (re)create the profile
        } on FirebaseAuthException {
          return 'An account with this email already exists.';
        }
      } else {
        return _authErrorMessage(e);
      }
    }

    try {
      final uid = credential.user!.uid;

      final user = HgUser(
        userId: uid,
        name: name.trim(),
        email: normalisedEmail,
        role: UserRole.homeowner, // every account owns its own household
        householdId: uid,
      );
      await _db.saveUser(user);

      // If this email was invited to a family group before registering,
      // grant this account VIEW access to that household too (Use Case
      // 4.3.15) -- it never replaces the household just created above.
      // The actual householdAccess grant (which only the household's
      // owner may write, per firestore.rules) happens the next time
      // that owner's own session runs _loadFamilyGroupFor -- its
      // self-heal step grants access to every non-pending member,
      // which this registering account now is.
      // Invitations sent to this email before registering are NOT joined
      // automatically: they show up for the user to accept or decline
      // (see invitesForMe / acceptInvite).

      currentUser = user;
      _userCache[user.userId] = user;
      await sendVerificationEmail();
      await Future.wait(
          [_loadHouseholdData(), _loadFamilyGroupFor(ownHouseholdId), _loadMyMemberships()]);
      notifyListeners();
      return null;
    } catch (e) {
      // Roll the Auth account back out so this email isn't left
      // permanently stuck on a profile-less account (the bug this
      // comment is fixing) -- retrying registration should always work.
      try {
        await credential.user?.delete();
      } catch (_) {
        await _auth.signOut();
      }
      return 'Registration could not be completed: $e';
    }
  }

  Future<String?> login({required String email, required String password}) async {
    final normalisedEmail = email.trim().toLowerCase();
    try {
      final credential = await _auth.signInWithEmailAndPassword(
        email: normalisedEmail,
        password: password,
      );
      final profile = await _db.loadUser(credential.user!.uid);
      if (profile == null) {
        await _auth.signOut();
        return 'This account has no profile yet. Switch to Register and '
            'use the same email and password to finish setting it up.';
      }
      currentUser = profile;
      _userCache[profile.userId] = profile;
      await Future.wait(
          [_loadHouseholdData(), _loadFamilyGroupFor(ownHouseholdId), _loadMyMemberships()]);
      notifyListeners();
      return null;
    } on FirebaseAuthException catch (e) {
      return _authErrorMessage(e);
    } catch (e) {
      return 'Could not sign in: $e';
    }
  }

  /// Changes the password after checking the current one (Firebase also
  /// requires a recent sign-in for this). Null on success, else why not.
  Future<String?> changePassword(String current, String next) async {
    final user = currentUser;
    final fbUser = _auth.currentUser;
    if (user == null || fbUser == null) return 'You are not signed in.';
    try {
      await fbUser.reauthenticateWithCredential(
          EmailAuthProvider.credential(email: user.email, password: current));
    } on FirebaseAuthException catch (e) {
      return e.code == 'invalid-credential' || e.code == 'wrong-password'
          ? 'The current password is incorrect.'
          : _authErrorMessage(e);
    }
    try {
      await fbUser.updatePassword(next);
      return null;
    } on FirebaseAuthException catch (e) {
      return _authErrorMessage(e);
    } catch (e) {
      return 'Could not change the password: $e';
    }
  }

  /// Emails a password-reset link. Returns null when sent (or when no such
  /// account exists: Firebase doesn't reveal which), else why it failed.
  Future<String?> sendPasswordReset(String email) async {
    final e = email.trim().toLowerCase();
    if (!e.contains('@')) return 'Please enter a valid email.';
    try {
      await _auth.sendPasswordResetEmail(email: e);
      return null;
    } on FirebaseAuthException catch (err) {
      if (err.code == 'user-not-found') return null;
      return _authErrorMessage(err);
    } catch (err) {
      return 'Could not send the email: $err';
    }
  }

  String _authErrorMessage(FirebaseAuthException e) {
    switch (e.code) {
      case 'email-already-in-use':
        return 'An account with this email already exists.';
      case 'invalid-email':
        return 'Please enter a valid email.';
      case 'weak-password':
        return 'Password must be at least 6 characters.';
      case 'user-not-found':
        return 'No account found for this email.';
      case 'invalid-credential':
      case 'wrong-password':
        // Modern Firebase Auth deliberately returns this same code for
        // both "no such account" and "wrong password" so a caller can't
        // tell which it is -- don't claim to know which one it was.
        return 'Incorrect email or password.';
      case 'too-many-requests':
        return 'Too many attempts. Please try again later.';
      case 'network-request-failed':
        return 'Network error — check your internet connection.';
      default:
        return e.message ?? 'Something went wrong. Please try again.';
    }
  }

  Future<void> logout() async {
    await soundGuardianService.stop();
    await BackgroundListening.stop();
    await BackgroundListening.remember(false);
    soundGuardianEnabled = false;
    currentUser = null;
    _clearHouseholdData();
    await _auth.signOut();
    notifyListeners();
  }

  // --------------------------------------------------------- Settings
  Future<void> setAiApiKey(String? key) async {
    _aiApiKey = (key == null || key.trim().isEmpty) ? null : key.trim();
    await _settings.saveAiApiKey(_aiApiKey);
    notifyListeners();
  }

  String? get aiApiKeyMasked {
    if (!hasLiveAiKey) return null;
    final k = _effectiveAiKey!;
    if (k.length <= 8) return '••••••••';
    return '${k.substring(0, 6)}••••••${k.substring(k.length - 4)}';
  }

  // ------------------------------------------------- Household getters
  // (The underlying lists are already scoped to the signed-in household
  // by _loadHouseholdData's Firestore queries, so no extra filtering is
  // needed here.)
  List<Inspection> get inspections => [..._inspections].sortedByDateDesc();

  List<Hazard> hazardsOf(String inspectionId) =>
      _hazards.where((h) => h.inspectionId == inspectionId).toList();

  SafetyScoreRecord? scoreOf(String inspectionId) =>
      _scores.where((s) => s.inspectionId == inspectionId).firstOrNull;

  List<Appliance> get appliances => _appliances;

  Reminder? reminderOf(String applianceId) =>
      _reminders.where((r) => r.applianceId == applianceId).firstOrNull;

  /// Changes the signed-in user's display name (Settings > Account).
  /// Returns an error message, or null on success.
  Future<String?> updateUserName(String name) async {
    final user = currentUser;
    final n = name.trim();
    if (user == null) return 'Not signed in.';
    if (n.isEmpty) return 'Name cannot be empty.';
    if (n.length > 40) return 'Name must be 40 characters or fewer.';
    if (n == user.name) return null;
    final old = user.name;
    user.name = n;
    notifyListeners();
    try {
      await _db.saveUser(user);
      return null;
    } catch (e) {
      user.name = old;
      notifyListeners();
      return 'Could not save the name: $e';
    }
  }

  /// Newest first, except open maintenance reminders, which are pinned at
  /// the top (soonest due first): they need the user to act, and their
  /// timestamp is the due date at 00:00, so by time alone a reminder due
  /// today sank below every alert raised later that day.
  List<HgAlert> get alerts {
    final reminders = _reminderAlerts
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final rest = [..._alerts]..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return [...reminders, ...rest];
  }

  List<HgAlert> get _reminderAlerts {
    final out = <HgAlert>[];
    for (final a in appliances) {
      final r = reminderOf(a.applianceId);
      if (r == null) continue;
      final daysLeft = r.dueDate.difference(DateTime.now()).inDays;
      if (r.status == ReminderStatus.done) continue;
      if (daysLeft <= 14) {
        out.add(HgAlert(
          alertId: 'reminder-${r.reminderId}',
          householdId: householdId,
          source: 'Appliance Passport',
          message: daysLeft < 0
              ? 'Maintenance for ${a.brand} ${a.model} is overdue.'
              : 'Maintenance for ${a.brand} ${a.model} is due in $daysLeft day(s).',
          severity: daysLeft < 0 ? HazardSeverity.high : HazardSeverity.moderate,
          timestamp: r.dueDate,
        ));
      }
    }
    return out;
  }

  int get unreadAlertCount =>
      _alerts.where((a) => !a.read).length + _reminderAlerts.length;

  FloorPlan? get currentFloorPlan => [..._floorPlans].sortedByUpdatedDesc().firstOrNull;

  List<Room> get currentRooms => currentFloorPlan == null
      ? []
      : _rooms.where((r) => r.planId == currentFloorPlan!.planId).toList();

  EscapePlan? get currentEscapePlan => currentFloorPlan == null
      ? null
      : _escapePlans
          .where((e) => e.planId == currentFloorPlan!.planId)
          .firstOrNull;

  /// The inspection whose hazards a floor-plan room shows: the most recent
  /// inspection of that room in Inspection History -- the same "latest per
  /// room" rule the household Safety Score uses. An inspection belongs to
  /// a room when it was linked to it, or, when it has no link to a room of
  /// the current plan (taken before this plan was generated, or before
  /// any plan existed), when its room type matches -- going to the first
  /// room of that type.
  Inspection? latestInspectionForRoom(String roomId) {
    final rooms = currentRooms;
    final room = rooms.where((r) => r.roomId == roomId).firstOrNull;
    if (room == null) return null;
    final roomIds = rooms.map((r) => r.roomId).toSet();
    bool belongs(Inspection i) {
      if (i.roomId != null && roomIds.contains(i.roomId)) return i.roomId == roomId;
      return i.roomLabel == room.roomType &&
          rooms.firstWhere((r) => r.roomType == i.roomLabel).roomId == roomId;
    }

    return inspections
        .where((i) => _timeCursor == null || !i.date.isAfter(_timeCursor!))
        .where(belongs)
        .firstOrNull;
  }

  // ------------------------------------------------ floor plan time replay
  DateTime? _timeCursor;

  /// When set, the floor plan (2D, 3D and the dashboard twin) shows each
  /// room as of this moment: its latest inspection up to then. View-only;
  /// nothing stored changes.
  DateTime? get timeCursor => _timeCursor;

  void setTimeCursor(DateTime? t) {
    if (t == _timeCursor) return;
    _timeCursor = t;
    notifyListeners();
  }

  /// Back to "now" without notifying (used while a screen is disposed).
  void resetTimeCursorQuietly() => _timeCursor = null;

  /// Hazard markers for a floor-plan room: exactly the hazards of that
  /// room's latest inspection (see [latestInspectionForRoom]).
  List<Hazard> hazardsForRoom(String roomId) {
    final inspection = latestInspectionForRoom(roomId);
    // Hazards marked as fixed stay on record but leave the plan.
    return inspection == null
        ? []
        : hazardsOf(inspection.inspectionId).where((h) => !h.isFixed).toList();
  }

  /// Where each hazard marker in [room] is drawn (0..1 of the room),
  /// pinned onto the object the AI Safety Inspector said it's next to
  /// unless the homeowner has moved it by hand (Use Case 4.3.12).
  Map<String, ({double x, double y})> hazardPositionsForRoom(Room room) =>
      FloorPlanService.resolveHazardPositions(
        room,
        currentFloorPlan?.doors ?? const [],
        hazardsForRoom(room.roomId),
        allRooms: currentRooms,
      );

  /// Lets the homeowner nudge a hazard marker to where it actually
  /// belongs in the room; from then on it stays where they put it
  /// instead of following its anchor object.
  Future<void> updateHazardPosition(
      String hazardId, double relX, double relY) async {
    _requireOwner();
    final h = _hazards.where((h) => h.hazardId == hazardId).firstOrNull;
    if (h == null) return;
    h.relX = relX.clamp(0.0, 1.0);
    h.relY = relY.clamp(0.0, 1.0);
    h.manuallyPlaced = true;
    await _db.saveHazard(h);
    notifyListeners();
  }

  /// Marks (or corrects) where a hazard is in its inspection photo, as
  /// [x0, y0, x1, y1] fractions of the photo.
  Future<void> updateHazardImageBox(String hazardId, List<double> box) async {
    _requireOwner();
    final h = _hazards.where((h) => h.hazardId == hazardId).firstOrNull;
    if (h == null) return;
    h.imageBox = [for (final v in box) v.clamp(0.0, 1.0)];
    await _db.saveHazard(h);
    notifyListeners();
  }

  /// Puts a hand-moved hazard marker back on its AI-detected anchor.
  Future<void> resetHazardPosition(String hazardId) async {
    _requireOwner();
    final h = _hazards.where((h) => h.hazardId == hazardId).firstOrNull;
    if (h == null) return;
    h.manuallyPlaced = false;
    await _db.saveHazard(h);
    notifyListeners();
  }

  List<Appliance> appliancesForRoom(String roomId) =>
      appliances.where((a) => a.roomId == roomId && a.placedOnFloorPlan).toList();

  List<FamilyGroupMember> get familyMembers => _members;

  HgUser? userById(String? id) => id == null ? null : _userCache[id];

  /// The household's overall Safety Score: the rule-engine average of the
  /// most recent inspection score for each distinct room label (Use Case
  /// 4.3.13 / Section 2.3.5).
  int get householdSafetyScore {
    final latestByRoom = <String, int>{};
    for (final i in inspections) {
      final s = scoreOf(i.inspectionId);
      if (s == null) continue;
      latestByRoom.putIfAbsent(i.roomLabel, () => s.score);
    }
    return SafetyScoringEngine.householdScore(latestByRoom.values.toList());
  }

  String get householdRiskLevel =>
      SafetyScoringEngine.riskLevelFor(householdSafetyScore);

  // ---------------------------------------------------- AI Safety Inspector
  /// Why the last inspection fell back to the offline engine even though
  /// an AI API key is set (bad key, no network, ...), or null.
  String? lastAiFailure;

  /// Runs hazard detection on [imageBytes]. With a live AI key set, a
  /// failed call throws [AiAnalysisException] rather than returning the
  /// offline engine's made-up hazards, which would look like (and be
  /// scored as) a real inspection of this photo.
  Future<({List<DetectedHazard> hazards, String source, String? model})> _detectHazards(
      String roomLabel, Uint8List imageBytes,
      {bool mainModelOnly = false}) async {
    final ai = mainModelOnly ? _mainModelService : aiVisionService;
    final detected = await ai.analyseRoomImage(
      roomType: roomLabel,
      imageBytes: imageBytes,
    );
    lastAiFailure = ai.lastFailure;
    if (hasLiveAiKey && ai.lastSource == 'offline-demo') {
      throw AiAnalysisException(mainModelOnly
          ? '${aiModelName(liveAiProvider, mainAiModel)} is still busy: '
              '${ai.lastFailure ?? 'unknown error'}'
          : '$liveAiProviderName could not analyse the photo: '
              '${ai.lastFailure ?? 'unknown error'}');
    }
    return (hazards: detected, source: ai.lastSource, model: ai.lastModel);
  }

  /// The model a full-quality analysis comes from with the current key
  /// (the first in Gemini's chain), or null when it can't be told.
  String? get mainAiModel => switch (liveAiProvider) {
        'gemini' => GeminiVisionService.models.first,
        'groq' => GroqVisionService.defaultModel,
        _ => null,
      };

  /// Only the main model: no smaller Gemini models, no Groq backup.
  AIVisionService get _mainModelService => switch (liveAiProvider) {
        'gemini' => GeminiVisionService(_effectiveAiKey!,
            client: _aiHttpClient, modelChain: [GeminiVisionService.models.first]),
        _ => aiVisionService,
      };

  /// True when [inspection] was answered by a backup (a smaller Gemini
  /// model, Groq standing in for Gemini, or the offline engine) while a
  /// live key is set, so re-analysing on the main model could find more.
  bool isBackupAnalysis(Inspection inspection) {
    if (!hasLiveAiKey) return false;
    final by = inspection.analysedBy;
    if (by == null) return false; // older record: unknown
    if (by == 'offline-demo') return true;
    if (by != liveAiProvider) return true;
    final main = mainAiModel;
    return main != null &&
        inspection.analysedModel != null &&
        inspection.analysedModel != main;
  }

  Future<Inspection> runInspection({
    required String roomLabel,
    required Uint8List imageBytes,
  }) async {
    _requireOwner();
    final detection = await _detectHazards(roomLabel, imageBytes);

    final matchingRoom =
        currentRooms.where((r) => r.roomType == roomLabel).firstOrNull;
    final inspectionId = _uuid.v4();

    final inspection = Inspection(
      inspectionId: inspectionId,
      householdId: householdId,
      createdByUserId: currentUser!.userId,
      roomLabel: roomLabel,
      roomId: matchingRoom?.roomId,
      imageBase64: base64Encode(imageBytes),
      analysedBy: detection.source,
      analysedModel: detection.model,
    );
    await _db.saveInspection(inspection);
    _upsert(_inspections, [inspection], (x) => x.inspectionId);

    await _storeDetection(inspection, detection.hazards);
    notifyListeners();
    return inspection;
  }

  /// Runs hazard detection again on an existing inspection's photo (e.g.
  /// one analysed offline before an API key was added) and replaces its
  /// hazards and Safety Score with the new result.
  ///
  /// [mainModelOnly]: only the main model may answer (used to redo a
  /// backup model's result); if it is still busy this throws and the
  /// inspection is left unchanged.
  Future<void> reanalyseInspection(String inspectionId,
      {bool mainModelOnly = false}) async {
    _requireOwner();
    final inspection =
        _inspections.where((i) => i.inspectionId == inspectionId).firstOrNull;
    if (inspection == null || inspection.imageBase64.isEmpty) return;
    final detection = await _detectHazards(
        inspection.roomLabel, base64Decode(inspection.imageBase64),
        mainModelOnly: mainModelOnly);

    for (final h in _hazards.where((h) => h.inspectionId == inspectionId).toList()) {
      await _db.deleteHazard(h.hazardId);
    }
    _hazards.removeWhere((h) => h.inspectionId == inspectionId);
    for (final s in _scores.where((s) => s.inspectionId == inspectionId).toList()) {
      await _db.deleteSafetyScore(s.scoreId);
    }
    _scores.removeWhere((s) => s.inspectionId == inspectionId);

    inspection.analysedBy = detection.source;
    inspection.analysedModel = detection.model;
    await _db.saveInspection(inspection);
    await _storeDetection(inspection, detection.hazards);
    notifyListeners();
  }

  /// Saves [detected] as [inspection]'s hazards, scores them and raises
  /// alerts for critical ones.
  Future<void> _storeDetection(
      Inspection inspection, List<DetectedHazard> detected) async {
    final roomLabel = inspection.roomLabel;
    final hazards = detected
        .map((d) => Hazard(
              hazardId: _uuid.v4(),
              inspectionId: inspection.inspectionId,
              householdId: householdId,
              roomId: inspection.roomId,
              type: d.type,
              severity: hazardSeverityFromString(d.severity),
              description: d.description,
              recommendation: d.recommendation,
              relX: d.relX,
              relY: d.relY,
              anchor: d.anchor,
              imageBox: d.imageBox,
            ))
        .toList();
    if (hazards.isNotEmpty) {
      await _db.saveHazardsBatch(hazards);
      _upsert(_hazards, hazards, (x) => x.hazardId);
    }

    final result = SafetyScoringEngine.scoreFor(hazards);
    final record = SafetyScoreRecord(
      scoreId: _uuid.v4(),
      inspectionId: inspection.inspectionId,
      householdId: householdId,
      score: result.score,
      riskLevel: result.riskLevel,
      breakdown: result.breakdown,
    );
    await _db.saveSafetyScore(record);
    _upsert(_scores, [record], (x) => x.scoreId);

    for (final h in hazards.where((h) => h.severity == HazardSeverity.critical)) {
      final alert = HgAlert(
        alertId: _uuid.v4(),
        householdId: householdId,
        source: 'AI Safety Inspector',
        message: 'Critical hazard detected in $roomLabel: ${h.type}.',
        severity: HazardSeverity.critical,
      );
      await _db.saveAlert(alert);
      _upsert(_alerts, [alert], (x) => x.alertId);
    }
  }

  /// Marks a hazard as dealt with (or undoes it) and re-scores its
  /// inspection: a fixed hazard no longer costs points.
  Future<void> setHazardFixed(String hazardId, bool fixed) async {
    _requireOwner();
    final h = _hazards.where((h) => h.hazardId == hazardId).firstOrNull;
    if (h == null || h.isFixed == fixed) return;
    h.fixedAt = fixed ? DateTime.now() : null;
    notifyListeners();
    await _db.saveHazard(h);
    final record = _scores.where((s) => s.inspectionId == h.inspectionId).firstOrNull;
    if (record != null) {
      final result = SafetyScoringEngine.scoreFor(hazardsOf(h.inspectionId));
      record
        ..score = result.score
        ..riskLevel = result.riskLevel
        ..breakdown = result.breakdown;
      await _db.saveSafetyScore(record);
    }
    notifyListeners();
  }

  /// Deletes an inspection together with everything it produced: its
  /// hazards (including any already placed as markers on the floor
  /// plan -- hazardsForRoom reads straight from the live `_hazards`
  /// list, so removing them here makes the markers disappear too) and
  /// its safety score record, so the household score no longer counts
  /// a reading that no longer exists.
  Future<void> deleteInspection(String inspectionId) async {
    _requireOwner();
    final orphanedHazards =
        _hazards.where((h) => h.inspectionId == inspectionId).toList();
    final orphanedScore =
        _scores.where((s) => s.inspectionId == inspectionId).firstOrNull;

    await _db.deleteInspection(inspectionId);
    for (final h in orphanedHazards) {
      await _db.deleteHazard(h.hazardId);
    }
    if (orphanedScore != null) {
      await _db.deleteSafetyScore(orphanedScore.scoreId);
    }

    _inspections.removeWhere((i) => i.inspectionId == inspectionId);
    _hazards.removeWhere((h) => h.inspectionId == inspectionId);
    if (orphanedScore != null) {
      _scores.removeWhere((s) => s.scoreId == orphanedScore.scoreId);
    }
    notifyListeners();
  }

  // ---------------------------------------------------- Appliance Passport
  Future<Appliance> registerAppliance({
    Uint8List? nameplateImageBytes,
    String? manualBrand,
    String? manualModel,
    required String category,
    required String roomLabel,
    String? roomId,
    required DateTime purchaseDate,
    required int estimatedLifespanYears,
  }) async {
    _requireOwner();
    String brand = manualBrand ?? '';
    String model = manualModel ?? '';
    String finalCategory = category;

    if (nameplateImageBytes != null &&
        (manualBrand == null || manualModel == null)) {
      final result = await aiVisionService.analyseApplianceNameplate(
          imageBytes: nameplateImageBytes);
      if (result.recognised) {
        brand = manualBrand ?? (result.brand ?? brand);
        model = manualModel ?? (result.model ?? model);
        finalCategory = result.category ?? finalCategory;
      }
    }

    final applianceId = _uuid.v4();

    final appliance = Appliance(
      applianceId: applianceId,
      householdId: householdId,
      roomId: roomId,
      roomLabel: roomLabel,
      brand: brand.isEmpty ? 'Unknown brand' : brand,
      model: model.isEmpty ? 'Unknown model' : model,
      category: finalCategory,
      purchaseDate: purchaseDate,
      estimatedLifespanYears: estimatedLifespanYears,
      nameplateImageBase64:
          nameplateImageBytes == null ? null : base64Encode(nameplateImageBytes),
    );
    await _db.saveAppliance(appliance);
    _upsert(_appliances, [appliance], (x) => x.applianceId);

    final reminder = Reminder(
      reminderId: _uuid.v4(),
      applianceId: appliance.applianceId,
      householdId: householdId,
      dueDate: DateTime.now().add(const Duration(days: 180)),
      status: ReminderStatus.upcoming,
      notes: 'Routine maintenance / safety check.',
    );
    await _db.saveReminder(reminder);
    _upsert(_reminders, [reminder], (x) => x.reminderId);
    AlertNotifications.scheduleMaintenance(
      reminderId: reminder.reminderId,
      title: 'Maintenance reminder',
      body: 'Maintenance for ${appliance.brand} ${appliance.model} is due.',
      dueDate: reminder.dueDate,
    );

    notifyListeners();
    return appliance;
  }

  Future<NameplateResult> inspectNameplate(Uint8List imageBytes) =>
      aiVisionService.analyseApplianceNameplate(imageBytes: imageBytes);

  Future<void> setReminder({
    required String applianceId,
    required DateTime dueDate,
    String notes = '',
  }) async {
    _requireOwner();
    final existing = reminderOf(applianceId);
    final reminder = existing ??
        Reminder(
          reminderId: _uuid.v4(),
          applianceId: applianceId,
          householdId: householdId,
          dueDate: dueDate,
        );
    reminder.dueDate = dueDate;
    reminder.notes = notes;
    reminder.status = ReminderStatus.upcoming;
    await _db.saveReminder(reminder);
    if (existing == null) _upsert(_reminders, [reminder], (x) => x.reminderId);
    final a = _appliances.where((x) => x.applianceId == applianceId).firstOrNull;
    AlertNotifications.scheduleMaintenance(
      reminderId: reminder.reminderId,
      title: 'Maintenance reminder',
      body: a == null
          ? 'An appliance maintenance check is due.'
          : 'Maintenance for ${a.brand} ${a.model} is due.',
      dueDate: dueDate,
    );
    notifyListeners();
  }

  /// Marks an appliance's maintenance as done: records it, moves the due date
  /// to the next cycle so the current alert clears, and reschedules the phone
  /// reminder for the next date.
  Future<void> markReminderServiced(
      {required String reminderId, int nextInDays = 180}) async {
    _requireOwner();
    final r = _reminders.where((x) => x.reminderId == reminderId).firstOrNull;
    if (r == null) return;
    r.dueDate = DateTime.now().add(Duration(days: nextInDays));
    r.status = ReminderStatus.upcoming;
    await _db.saveReminder(r);
    final a = _appliances.where((x) => x.applianceId == r.applianceId).firstOrNull;
    AlertNotifications.scheduleMaintenance(
      reminderId: r.reminderId,
      title: 'Maintenance reminder',
      body: a == null
          ? 'An appliance maintenance check is due.'
          : 'Maintenance for ${a.brand} ${a.model} is due.',
      dueDate: r.dueDate,
    );
    notifyListeners();
  }

  /// Edits an already-registered appliance's details (Use Case 4.3.5).
  /// Its floor-plan placement (roomId/relX/relY/placedOnFloorPlan) and
  /// maintenance reminder are untouched -- those are managed separately
  /// (placeApplianceOnFloorPlan, setReminder).
  Future<void> updateAppliance({
    required String applianceId,
    required String brand,
    required String model,
    required String category,
    required String roomLabel,
    required DateTime purchaseDate,
    required int estimatedLifespanYears,
    Uint8List? nameplateImageBytes,
  }) async {
    _requireOwner();
    final a = _appliances.where((a) => a.applianceId == applianceId).firstOrNull;
    if (a == null) return;
    a.brand = brand.trim().isEmpty ? 'Unknown brand' : brand.trim();
    a.model = model.trim().isEmpty ? 'Unknown model' : model.trim();
    a.category = category;
    a.roomLabel = roomLabel;
    a.purchaseDate = purchaseDate;
    a.estimatedLifespanYears = estimatedLifespanYears;
    if (nameplateImageBytes != null) {
      a.nameplateImageBase64 = base64Encode(nameplateImageBytes);
    }
    await _db.saveAppliance(a);
    notifyListeners();
  }

  Future<void> removeAppliance(String applianceId) async {
    _requireOwner();
    await _db.deleteAppliance(applianceId);
    _appliances.removeWhere((a) => a.applianceId == applianceId);

    final reminder = reminderOf(applianceId);
    if (reminder != null) {
      await _db.deleteReminder(reminder.reminderId);
      AlertNotifications.cancelMaintenance(reminder.reminderId);
      _reminders.removeWhere((r) => r.applianceId == applianceId);
    }
    notifyListeners();
  }

  Future<void> placeApplianceOnFloorPlan({
    required String applianceId,
    required String roomId,
    required double relX,
    required double relY,
  }) async {
    _requireOwner();
    final a = _appliances.firstWhere((a) => a.applianceId == applianceId);
    a.roomId = roomId;
    a.relX = relX.clamp(0.05, 0.95);
    a.relY = relY.clamp(0.05, 0.95);
    a.placedOnFloorPlan = true;
    final room = currentRooms.where((r) => r.roomId == roomId).firstOrNull;
    if (room != null) a.roomLabel = room.roomType;
    await _db.saveAppliance(a);
    notifyListeners();
  }

  // --------------------------------------------- AI Floor Plan & Escape
  Future<void> generateFloorPlan(List<FloorPlanGeneratorInput> inputs) async {
    _requireOwner();
    // Each room's source photo travels with that Room document
    // (Room.photoBase64) rather than as a list on FloorPlan, so a
    // multi-room plan never risks exceeding Firestore's 1 MiB
    // per-document limit -- see FloorPlanService.generateGridLayout.
    // The AI reads each room photo for its size and the furniture in
    // it (and where), so the plan shows the room as it actually is.
    final layouts = await Future.wait(inputs.map((i) => aiVisionService
        .analyseRoomLayout(roomType: i.roomType, imageBytes: i.imageBytes)));
    final analysed = [
      for (var i = 0; i < inputs.length; i++)
        FloorPlanGeneratorInput(
          roomType: inputs[i].roomType,
          imageBytes: inputs[i].imageBytes,
          layout: layouts[i],
        ),
    ];

    // Rooms come back furnished, with a starting set of doors -- one per
    // pair of rooms that share a wall plus a front door on an outside
    // wall (Use Case 4.3.9) -- freely editable afterwards, not
    // regenerated on every render.
    final planId = _uuid.v4();
    final layout = FloorPlanService.generateLayout(
      planId: planId,
      householdId: householdId,
      rooms: analysed,
    );

    // Only now that the new plan is ready is the old one removed, so a
    // failed analysis never leaves the household without a floor plan.
    final oldPlan = currentFloorPlan;
    if (oldPlan != null) {
      for (final r in _rooms.where((r) => r.planId == oldPlan.planId)) {
        await _db.deleteRoom(r.roomId);
      }
      _rooms.removeWhere((r) => r.planId == oldPlan.planId);

      for (final e in _escapePlans.where((e) => e.planId == oldPlan.planId)) {
        await _db.deleteEscapePlan(e.escapePlanId);
      }
      _escapePlans.removeWhere((e) => e.planId == oldPlan.planId);

      await _db.deleteFloorPlan(oldPlan.planId);
      _floorPlans.removeWhere((p) => p.planId == oldPlan.planId);
    }

    final rooms = layout.rooms;
    final frontDoor = layout.doors.where((d) => d.roomBId == null).firstOrNull;
    final plan = FloorPlan(
      planId: planId,
      householdId: householdId,
      status: 'generated',
      exitRoomId: frontDoor?.roomAId,
      doors: layout.doors,
    );
    await _db.saveFloorPlan(plan);
    _upsert(_floorPlans, [plan], (x) => x.planId);

    await _db.saveRoomsBatch(rooms);
    _upsert(_rooms, rooms, (x) => x.roomId);

    await _relinkHazards(rooms);

    notifyListeners();
  }

  /// Runs the AI on [roomId]'s photo again and, if it recognises the
  /// furniture, replaces the room's furniture with what it found (where
  /// it was seen). Returns null on success, else why it failed.
  Future<String?> redetectRoomFurniture(String roomId) async {
    _requireOwner();
    final room = _rooms.where((r) => r.roomId == roomId).firstOrNull;
    final photo = room?.photoBase64;
    if (room == null || photo == null) return 'This room has no photo to analyse.';
    final layout = await aiVisionService.analyseRoomLayout(
        roomType: room.roomType, imageBytes: base64Decode(photo));
    final ok = FloorPlanService.applyDetectedLayout(room, layout,
        doors: currentFloorPlan?.doors ?? const []);
    await _db.saveRoom(room);
    notifyListeners();
    return ok ? null : (room.layoutFailure ?? 'The AI could not analyse the photo.');
  }

  /// Attaches existing hazards to the rooms of a newly generated plan:
  /// each hazard goes to the room of the same type its inspection was
  /// taken in, and is re-pinned to its anchor object there (rooms of the
  /// old plan, and any hand placement within them, no longer exist).
  Future<void> _relinkHazards(List<Room> rooms) async {
    final roomIds = rooms.map((r) => r.roomId).toSet();
    final changed = <Hazard>[];
    for (final h in _hazards) {
      if (h.roomId != null && roomIds.contains(h.roomId)) continue;
      final inspection =
          _inspections.where((i) => i.inspectionId == h.inspectionId).firstOrNull;
      if (inspection == null) continue;
      final room =
          rooms.where((r) => r.roomType == inspection.roomLabel).firstOrNull;
      if (room == null) continue;
      h.roomId = room.roomId;
      h.manuallyPlaced = false;
      changed.add(h);
    }
    if (changed.isNotEmpty) await _db.saveHazardsBatch(changed);
  }

  Future<void> updateRoom(Room updated) async {
    _requireOwner();
    final idx = _rooms.indexWhere((r) => r.roomId == updated.roomId);
    if (idx == -1) return;
    final clamped = FloorPlanService.clampToCanvas(updated);
    _rooms[idx] = clamped;
    await _db.saveRoom(clamped);

    final plan = currentFloorPlan;
    if (plan != null && plan.status != 'edited') {
      plan.status = 'edited';
      await _db.saveFloorPlan(plan);
    }
    notifyListeners();
  }

  Future<void> addRoom(String roomType) async {
    _requireOwner();
    final plan = currentFloorPlan;
    if (plan == null) return;
    final room = Room(
      roomId: _uuid.v4(),
      planId: plan.planId,
      householdId: householdId,
      roomType: roomType,
      width: 220,
      height: 160,
      x: 40,
      y: 40,
    );
    await _db.saveRoom(room);
    _upsert(_rooms, [room], (x) => x.roomId);
    notifyListeners();
  }

  Future<void> deleteRoom(String roomId) async {
    _requireOwner();
    await _db.deleteRoom(roomId);
    _rooms.removeWhere((r) => r.roomId == roomId);

    for (final h in _hazards.where((h) => h.roomId == roomId)) {
      h.roomId = null;
      await _db.saveHazard(h);
    }
    for (final a in _appliances.where((a) => a.roomId == roomId)) {
      a.roomId = null;
      a.placedOnFloorPlan = false;
      await _db.saveAppliance(a);
    }

    final plan = currentFloorPlan;
    if (plan != null &&
        plan.doors.any((d) => d.roomAId == roomId || d.roomBId == roomId)) {
      plan.doors.removeWhere((d) => d.roomAId == roomId || d.roomBId == roomId);
      await _db.saveFloorPlan(plan);
    }
    notifyListeners();
  }

  Future<void> setExitRoom(String roomId) async {
    _requireOwner();
    final plan = currentFloorPlan;
    if (plan == null) return;
    plan.exitRoomId = roomId;
    await _db.saveFloorPlan(plan);
    notifyListeners();
  }

  // ---------------------------------------------------------- Furniture
  Future<void> addFurniture(String roomId, String icon,
      {double relX = 0.5, double relY = 0.5}) async {
    _requireOwner();
    final room = currentRooms.where((r) => r.roomId == roomId).firstOrNull;
    if (room == null) return;
    room.furniture.add(FurniturePlacement(
      furnitureId: _uuid.v4(),
      icon: icon,
      relX: relX.clamp(0.0, 1.0),
      relY: relY.clamp(0.0, 1.0),
    ));
    await _db.saveRoom(room);
    notifyListeners();
  }

  /// Turns a furniture item 90 degrees clockwise on the plan.
  Future<void> rotateFurniture(String roomId, String furnitureId) async {
    _requireOwner();
    final room = currentRooms.where((r) => r.roomId == roomId).firstOrNull;
    if (room == null) return;
    final f = room.furniture.where((f) => f.furnitureId == furnitureId).firstOrNull;
    if (f == null) return;
    f.rotation = (f.rotation + 90) % 360;
    await _db.saveRoom(room);
    notifyListeners();
  }

  Future<void> updateFurniturePosition(
      String roomId, String furnitureId, double relX, double relY) async {
    _requireOwner();
    final room = currentRooms.where((r) => r.roomId == roomId).firstOrNull;
    if (room == null) return;
    final f = room.furniture.where((f) => f.furnitureId == furnitureId).firstOrNull;
    if (f == null) return;
    f.relX = relX.clamp(0.0, 1.0);
    f.relY = relY.clamp(0.0, 1.0);
    await _db.saveRoom(room);
    notifyListeners();
  }

  Future<void> updateFurnitureSize(
      String roomId, String furnitureId, double size) async {
    _requireOwner();
    final room = currentRooms.where((r) => r.roomId == roomId).firstOrNull;
    if (room == null) return;
    final f = room.furniture.where((f) => f.furnitureId == furnitureId).firstOrNull;
    if (f == null) return;
    f.size = size.clamp(12.0, 56.0);
    await _db.saveRoom(room);
    notifyListeners();
  }

  Future<void> deleteFurniture(String roomId, String furnitureId) async {
    _requireOwner();
    final room = currentRooms.where((r) => r.roomId == roomId).firstOrNull;
    if (room == null) return;
    room.furniture.removeWhere((f) => f.furnitureId == furnitureId);
    await _db.saveRoom(room);
    notifyListeners();
  }

  // -------------------------------------------------------------- Doors
  Future<void> addDoor(String roomAId, String? roomBId) async {
    _requireOwner();
    final plan = currentFloorPlan;
    final roomA = currentRooms.where((r) => r.roomId == roomAId).firstOrNull;
    if (plan == null || roomA == null) return;
    final roomB =
        roomBId == null ? null : currentRooms.where((r) => r.roomId == roomBId).firstOrNull;

    // Door position is (side of roomA, fraction along it) rather than a
    // raw canvas point, so it's always re-derived from roomA's current
    // rect and stays glued to the wall even after roomA is dragged or
    // resized. Default to the middle of roomA's left edge when there's
    // no shared wall to snap to (an exterior door, or two rooms that
    // don't actually touch) -- still fully draggable afterwards.
    final facing = roomB == null ? null : FloorPlanService.facingSide(roomA, roomB);

    plan.doors.add(Door(
      doorId: _uuid.v4(),
      roomAId: roomAId,
      roomBId: roomB?.roomId,
      side: facing?.side ?? 'left',
      t: facing?.t ?? 0.5,
    ));

    // Adding an "outside" door is the clearest possible signal of which
    // room the escape route should actually end at -- without this, the
    // route still targets whatever room was last marked (or
    // auto-picked) as the exit, which could easily be a different room
    // than the one that now has a real way out.
    if (roomB == null) {
      plan.exitRoomId = roomAId;
    }
    await _db.saveFloorPlan(plan);
    notifyListeners();
  }

  /// Slides a door along its current wall (0..1 fraction of that wall's
  /// length) -- it can't be dragged off the wall entirely, since its
  /// position is always derived from roomA's side/t, not a free x/y.
  Future<void> updateDoorT(String doorId, double t) async {
    _requireOwner();
    final plan = currentFloorPlan;
    if (plan == null) return;
    final door = plan.doors.where((d) => d.doorId == doorId).firstOrNull;
    if (door == null) return;
    door.t = t.clamp(0.0, 1.0);
    await _db.saveFloorPlan(plan);
    notifyListeners();
  }

  Future<void> deleteDoor(String doorId) async {
    _requireOwner();
    final plan = currentFloorPlan;
    if (plan == null) return;
    final removed = plan.doors.where((d) => d.doorId == doorId).firstOrNull;
    plan.doors.removeWhere((d) => d.doorId == doorId);

    // If that was the exit room's only exterior door, it's no longer a
    // meaningful exit room -- clear it so the proximity-based fallback
    // in routesToExit picks a sensible default again.
    if (removed != null &&
        removed.roomBId == null &&
        plan.exitRoomId == removed.roomAId &&
        !plan.doors.any((d) => d.roomAId == removed.roomAId && d.roomBId == null)) {
      plan.exitRoomId = null;
    }
    await _db.saveFloorPlan(plan);
    notifyListeners();
  }

  /// Which room the escape route actually targets -- not just whatever
  /// `plan.exitRoomId` happens to hold, which can go stale (e.g. it was
  /// set, or auto-picked, before an exterior door existed anywhere).
  /// Whichever room has a door marked "leads outside" (Door.roomBId ==
  /// null) is the clearest possible signal of the true exit, so that
  /// takes priority; `plan.exitRoomId` only wins when IT has such a
  /// door. This is a pure read -- it never writes `plan.exitRoomId`
  /// itself, so the UI stays in sync even before the next
  /// generateEscapeRoute() call persists the correction.
  String? get effectiveExitRoomId {
    final plan = currentFloorPlan;
    final rooms = currentRooms;
    if (plan == null || rooms.isEmpty) return null;
    final roomIds = rooms.map((r) => r.roomId).toSet();
    final roomsWithExteriorDoor = plan.doors
        .where((d) => d.roomBId == null && roomIds.contains(d.roomAId))
        .map((d) => d.roomAId)
        .toSet();
    if (roomsWithExteriorDoor.isNotEmpty) {
      if (plan.exitRoomId != null && roomsWithExteriorDoor.contains(plan.exitRoomId)) {
        return plan.exitRoomId;
      }
      return roomsWithExteriorDoor.first;
    }
    return plan.exitRoomId ?? EscapeRouteService.pickDefaultExit(rooms);
  }

  /// True when an exit has actually been defined: a door to the outside, or a
  /// room the user explicitly set as the exit. When false, the app should ask
  /// the user to mark an exit before generating an escape route, rather than
  /// guessing a default one.
  bool get hasDefinedExit {
    final plan = currentFloorPlan;
    final rooms = currentRooms;
    if (plan == null || rooms.isEmpty) return false;
    final roomIds = rooms.map((r) => r.roomId).toSet();
    final hasExteriorDoor =
        plan.doors.any((d) => d.roomBId == null && roomIds.contains(d.roomAId));
    final hasSetExit =
        plan.exitRoomId != null && roomIds.contains(plan.exitRoomId);
    return hasExteriorDoor || hasSetExit;
  }

  /// Rooms that cannot reach the exit through a door — cut off, usually because
  /// they have no connecting door. These are flagged on the plan so the user
  /// adds a door. Empty when no exit is defined yet (the user is prompted to
  /// mark one first instead).
  Set<String> get unreachableRoomIds {
    if (!hasDefinedExit) return {};
    final exitId = effectiveExitRoomId;
    if (exitId == null) return {};
    final reachable = routesToExit.keys.toSet();
    return {
      for (final r in currentRooms)
        if (r.roomId != exitId && !reachable.contains(r.roomId)) r.roomId
    };
  }

  Map<String, List<String>> get routesToExit {
    final rooms = currentRooms;
    final exitId = effectiveExitRoomId;
    if (exitId == null || rooms.isEmpty) return {};
    return EscapeRouteService.allRoutesToExit(rooms, exitId,
        doors: currentFloorPlan?.doors ?? const []);
  }

  Future<void> generateEscapeRoute() async {
    _requireOwner();
    final plan = currentFloorPlan;
    final rooms = currentRooms;
    if (plan == null || rooms.isEmpty) return;
    final exitId = effectiveExitRoomId!;
    plan.exitRoomId = exitId;
    await _db.saveFloorPlan(plan);
    final primary = EscapeRouteService.primaryRoute(rooms, exitId, doors: plan.doors);

    for (final e in _escapePlans.where((e) => e.planId == plan.planId)) {
      await _db.deleteEscapePlan(e.escapePlanId);
    }
    _escapePlans.removeWhere((e) => e.planId == plan.planId);

    final newEscapePlan = EscapePlan(
      escapePlanId: _uuid.v4(),
      planId: plan.planId,
      householdId: householdId,
      routeRoomIds: primary,
    );
    await _db.saveEscapePlan(newEscapePlan);
    _upsert(_escapePlans, [newEscapePlan], (x) => x.escapePlanId);
    notifyListeners();
  }

  Future<void> clearEscapeRoute() async {
    _requireOwner();
    final plan = currentFloorPlan;
    if (plan == null) return;
    for (final e in _escapePlans.where((e) => e.planId == plan.planId)) {
      await _db.deleteEscapePlan(e.escapePlanId);
    }
    _escapePlans.removeWhere((e) => e.planId == plan.planId);
    notifyListeners();
  }

  // ------------------------------------------------------- Family Group
  // Every account manages its own household's Family Group -- there's no
  // separate "homeowner" permission to gate this on any more, since
  // every account owns a household by construction (see ownHouseholdId).
  /// Invites [email] to this household: saved as a pending invitation
  /// and emailed (Gmail). They join only after accepting in the app.
  /// Returns null when invited and emailed; otherwise an error (nothing
  /// saved) or, prefixed with "EMAIL:", why only the email failed.
  Future<String?> inviteFamilyMember({
    required String name,
    required String email,
  }) async {
    final normalised = email.trim().toLowerCase();
    if (!normalised.contains('@')) return 'Please enter a valid email.';

    var group = _group;
    if (group == null) {
      group = FamilyGroup(groupId: _uuid.v4(), ownerId: ownHouseholdId);
      await _db.saveFamilyGroup(group);
      _group = group;
    }

    if (_members.any((m) => m.invitedEmail == normalised)) {
      return 'This person has already been invited.';
    }

    if (normalised == currentUser?.email.toLowerCase()) {
      return 'You cannot invite yourself.';
    }
    // Always pending: nobody joins a household without accepting. Their
    // own household stays theirs either way -- membership only adds VIEW
    // access to this one (Use Case 4.3.15).
    final member = FamilyGroupMember(
      memberId: _uuid.v4(),
      groupId: group.groupId,
      invitedName: name.trim(),
      invitedEmail: normalised,
      isPending: true,
      invitedByName: currentUser?.name,
      invitedByEmail: currentUser?.email,
    );
    await _db.saveFamilyMember(member);
    _members.add(member);
    notifyListeners();

    final mailError = await InviteMailer.sendInvitation(
      toEmail: normalised,
      toName: name.trim(),
      inviterName: currentUser?.name ?? 'A Home Safety Inspection System user',
      inviterEmail: currentUser?.email ?? '',
    );
    return mailError == null ? null : 'EMAIL:$mailError';
  }

  /// Leaves the household you are viewing (one you joined through its
  /// Family Group): your access ends and you return to your own home.
  Future<String?> leaveCurrentHousehold() async {
    final me = currentUser?.userId;
    final hid = householdId;
    if (me == null || hid == ownHouseholdId) return 'You can’t leave your own household.';
    try {
      final mine = _members.where((m) => m.userId == me).toList();
      await _db.revokeHouseholdAccess(hid, me);
      for (final m in mine) {
        await _db.deleteFamilyMember(m.memberId);
      }
      _joinedHouseholdIds = [..._joinedHouseholdIds]..remove(hid);
      await switchHousehold(ownHouseholdId);
      await _loadMyMemberships();
      notifyListeners();
      return null;
    } catch (e) {
      return 'Could not leave this household: $e';
    }
  }

  /// Permanently deletes this account: everything in your own household,
  /// your Family Group (members lose access), your memberships of other
  /// households, any invitations sent to you, your profile, and finally the
  /// sign-in itself. Firebase asks for the password again first.
  /// Returns null on success, else why it stopped.
  Future<String?> deleteAccount(String password) async {
    final user = currentUser;
    final fbUser = _auth.currentUser;
    if (user == null || fbUser == null) return 'You are not signed in.';
    try {
      await fbUser.reauthenticateWithCredential(
          EmailAuthProvider.credential(email: user.email, password: password));
    } on FirebaseAuthException catch (e) {
      return _authErrorMessage(e);
    }
    try {
      await soundGuardianService.stop();
      await BackgroundListening.stop();
      await BackgroundListening.remember(false);
      soundGuardianEnabled = false;
      final me = user.userId;
      // 1. Leave every household I joined, and drop invitations to me.
      for (final m in await _db.loadMyMemberships(me)) {
        final group = await _db.loadFamilyGroupById(m.groupId);
        if (group != null) await _db.revokeHouseholdAccess(group.ownerId, me);
        await _db.deleteFamilyMember(m.memberId);
      }
      for (final inv in await _db.findPendingInvites(user.email.toLowerCase())) {
        await _db.deleteFamilyMember(inv.memberId);
      }
      // 2. My own Family Group: members lose access, then the group goes.
      final group = await _db.loadFamilyGroupByOwner(me);
      if (group != null) {
        for (final m in await _db.loadFamilyMembers(group.groupId)) {
          if (m.userId != null) await _db.revokeHouseholdAccess(me, m.userId!);
          await _db.deleteFamilyMember(m.memberId);
        }
        await _db.deleteFamilyGroup(group.groupId);
      }
      // 3. Everything in my household, then my profile, then the sign-in.
      await _db.deleteHouseholdData(me);
      await _db.deleteUserProfile(me);
      await fbUser.delete();
    } catch (e) {
      return 'Could not finish deleting the account: $e';
    }
    for (final r in _reminders) {
      AlertNotifications.cancelMaintenance(r.reminderId);
    }
    currentUser = null;
    _clearHouseholdData();
    notifyListeners();
    return null;
  }

  /// The owner lets a member edit the household, or makes them view-only
  /// again. Takes effect on the member's devices straight away.
  Future<void> setMemberCanEdit(String memberId, bool canEdit) async {
    if (householdId != ownHouseholdId) throw const ViewOnlyHouseholdException();
    final member = _members.where((m) => m.memberId == memberId).firstOrNull;
    if (member == null || member.canEdit == canEdit) return;
    member.canEdit = canEdit;
    notifyListeners();
    // Only canEdit: saving the whole record from a roster that hadn't caught
    // up yet could undo a member's acceptance.
    await _db.updateFamilyMember(memberId, {'canEdit': canEdit});
    if (member.userId != null && !member.isPending) {
      await _db.grantHouseholdAccess(ownHouseholdId, member.userId!,
          memberId: member.memberId, canEdit: canEdit);
    }
  }

  Future<void> removeFamilyMember(String memberId) async {
    final member = _members.where((m) => m.memberId == memberId).firstOrNull;
    if (member == null) return;

    if (member.userId != null) {
      await _db.revokeHouseholdAccess(ownHouseholdId, member.userId!);
    }
    await _db.deleteFamilyMember(memberId);
    _members.removeWhere((m) => m.memberId == memberId);
    notifyListeners();
  }

  // ------------------------------------------------------------- Alerts
  Future<void> markAlertRead(String alertId) async {
    if (alertId.startsWith('reminder-')) return;
    final a = _alerts.where((a) => a.alertId == alertId).firstOrNull;
    if (a == null) return;
    a.read = true;
    await _db.saveAlert(a);
    notifyListeners();
  }

  Future<void> markAllAlertsRead() async {
    final unread = _alerts.where((a) => !a.read).toList();
    if (unread.isEmpty) return;
    for (final a in unread) {
      a.read = true;
    }
    await _db.saveAlertsBatch(unread);
    notifyListeners();
  }

  /// Raises a household Alert from the Fire Drill simulation -- e.g. the
  /// drill found a room that gets cut off, or the exit itself blocked.
  /// Saved to Firestore like any other Alert, so every Family Member's
  /// device pops it (Use Case 4.3.15) -- turning the drill's finding into
  /// something the household actually acts on.
  Future<void> addFireDrillAlert(String message,
      {HazardSeverity severity = HazardSeverity.critical}) async {
    final alert = HgAlert(
      alertId: _uuid.v4(),
      householdId: householdId,
      source: 'Fire Drill',
      message: message,
      severity: severity,
    );
    await _db.saveAlert(alert);
    _upsert(_alerts, [alert], (x) => x.alertId);
    _popNewAlerts();
    notifyListeners();
  }

  Future<void> addSoundAlert(String label, double confidence, {String? heardBy}) async {
    final alert = HgAlert(
      alertId: _uuid.v4(),
      householdId: householdId,
      source: 'Sound Guardian',
      message: '$label detected (${(confidence * 100).round()}% confidence'
          '${heardBy == null ? '' : ', $heardBy'}).',
      severity: isDangerSound(label) ? HazardSeverity.critical : HazardSeverity.moderate,
    );
    await _db.saveAlert(alert);
    _upsert(_alerts, [alert], (x) => x.alertId);
    _popNewAlerts();
    notifyListeners();
  }

  /// The audio input Sound Guardian listens on (null: default mic).
  InputDevice? soundInputDevice;

  /// Turns real-time listening on or off. Returns null on success, else
  /// why the microphone couldn't be started (Sound Guardian stays off).
  ///
  /// While on, it keeps listening on every page, with the app in the
  /// background and with the screen off (an Android foreground service
  /// with a notification), and it turns itself back on at the next launch.
  Future<String?> toggleSoundGuardian(bool enabled) async {
    soundGuardianEnabled = enabled;
    notifyListeners();
    if (!enabled) {
      await soundGuardianService.stop();
      await BackgroundListening.stop();
      await BackgroundListening.remember(false);
      return null;
    }
    // Start the background service first: Android only grants background
    // microphone access to a service started while the app is visible.
    final bgError = await BackgroundListening.start();
    if (bgError != null) debugPrint('Sound Guardian keeps listening only in the foreground: $bgError');
    final error = await soundGuardianService.start(
      (c) {
        // The recogniser's name (YAMNet) isn't part of the alert text.
        addSoundAlert(c.label, c.confidence);
        BackgroundListening.showDetection(c.label, c.confidence);
      },
      device: soundInputDevice,
    );
    if (error != null) {
      soundGuardianEnabled = false;
      await BackgroundListening.stop();
      notifyListeners();
    } else {
      await BackgroundListening.remember(true);
    }
    return error;
  }

  /// Turns Sound Guardian back on after a restart if it was left on.
  Future<void> resumeSoundGuardianIfWanted() async {
    if (soundGuardianEnabled || currentUser == null) return;
    if (await BackgroundListening.wasOn()) await toggleSoundGuardian(true);
  }

  /// Switches the input Sound Guardian listens on, restarting it if on.
  Future<String?> setSoundInputDevice(InputDevice? device) async {
    soundInputDevice = device;
    notifyListeners();
    return soundGuardianEnabled ? toggleSoundGuardian(true) : null;
  }

}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

extension _SortInspections on List<Inspection> {
  List<Inspection> sortedByDateDesc() =>
      [...this]..sort((a, b) => b.date.compareTo(a.date));
}

extension _SortFloorPlans on List<FloorPlan> {
  List<FloorPlan> sortedByUpdatedDesc() =>
      [...this]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
}

/// Thrown when a family member tries to change a household they only view.
class ViewOnlyHouseholdException implements Exception {
  const ViewOnlyHouseholdException();
  String get message =>
      'You can view this family member’s home, but its owner hasn’t given you permission to make changes.';
  @override
  String toString() => message;
}
