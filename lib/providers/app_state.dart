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
import '../services/gemini_vision_service.dart';
import '../services/local_settings_store.dart';
import '../services/safety_scoring_service.dart';
import '../services/sound_guardian_service.dart';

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
  final SoundGuardianService soundGuardianService = MockSoundGuardianService();

  /// HTTP client for the live AI services; tests pass a fake one.
  final http.Client? _aiHttpClient;

  AppState({
    FirebaseAuth? auth,
    FirestoreService? firestoreService,
    @visibleForTesting this._aiHttpClient,
    @visibleForTesting this._builtInAiKey = kBuiltInAiApiKey,
  })  : _auth = auth ?? FirebaseAuth.instance,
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
  /// ('sk-ant-...') selects Claude Vision, any other key (a Google AI
  /// Studio key) selects Gemini.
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

  /// 'claude', 'gemini', or null when running the offline engine.
  String? get liveAiProvider => !hasLiveAiKey
      ? null
      : (_effectiveAiKey!.startsWith('sk-ant-') ? 'claude' : 'gemini');

  String get liveAiProviderName =>
      liveAiProvider == 'claude' ? 'Claude Vision' : 'Google Gemini';

  AIVisionService get aiVisionService => switch (liveAiProvider) {
        'claude' => ClaudeVisionService(_effectiveAiKey!, client: _aiHttpClient),
        'gemini' => GeminiVisionService(_effectiveAiKey!, client: _aiHttpClient),
        _ => MockAIVisionService(),
      };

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
  }

  /// The Family Group *display* (owner + member roster) follows
  /// whichever household [hid] is passed in -- your own at login, or
  /// whatever's currently active after [switchHousehold], so viewing
  /// another household shows ITS members. Management stays safe because
  /// FamilyGroupScreen only shows the invite/remove controls when
  /// [householdId] == [ownHouseholdId]; the Firestore rules enforce the
  /// same thing server-side regardless of what the UI shows.
  Future<void> _loadFamilyGroupFor(String hid) async {
    _group = await _db.loadFamilyGroupByOwner(hid);
    if (_group != null) {
      _members = await _db.loadFamilyMembers(_group!.groupId);
      final owner = _userCache[hid] ?? await _db.loadUser(hid);
      if (owner != null) _userCache[owner.userId] = owner;
      for (final m in _members) {
        final uid = m.userId;
        if (uid != null && !_userCache.containsKey(uid)) {
          final u = await _db.loadUser(uid);
          if (u != null) _userCache[u.userId] = u;
        }
        // Self-heals the householdAccess rule doc for any member who
        // joined before that bookkeeping existed, or was otherwise
        // missed -- cheap no-op when it's already there. Only the
        // household's own owner may write that doc (firestore.rules),
        // so this only runs while looking at your own household.
        if (uid != null && m.isPending == false && hid == ownHouseholdId) {
          await _db.grantHouseholdAccess(hid, uid);
        }
      }
    } else {
      _members = [];
    }
  }

  /// Other households this account has been granted view access to by
  /// joining their owner's Family Group (see [availableHouseholds]).
  Future<void> _loadMyMemberships() async {
    final uid = currentUser?.userId;
    if (uid == null) return;
    _joinedHouseholdIds = await _db.loadJoinedHouseholdIds(uid);
    for (final hid in _joinedHouseholdIds) {
      if (!_userCache.containsKey(hid)) {
        final owner = await _db.loadUser(hid);
        if (owner != null) _userCache[owner.userId] = owner;
      }
    }
  }

  void _clearHouseholdData() {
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
      final invite = await _db.findPendingInvite(normalisedEmail);
      if (invite != null) {
        final group = await _db.loadFamilyGroupById(invite.groupId);
        if (group != null) {
          invite.userId = uid;
          invite.isPending = false;
          await _db.saveFamilyMember(invite);
        }
      }

      currentUser = user;
      _userCache[user.userId] = user;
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
    soundGuardianService.stop();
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

  List<HgAlert> get alerts => [
        ..._alerts,
        ..._reminderAlerts,
      ]..sort((a, b) => b.timestamp.compareTo(a.timestamp));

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

    return inspections.where(belongs).firstOrNull;
  }

  /// Hazard markers for a floor-plan room: exactly the hazards of that
  /// room's latest inspection (see [latestInspectionForRoom]).
  List<Hazard> hazardsForRoom(String roomId) {
    final inspection = latestInspectionForRoom(roomId);
    return inspection == null ? [] : hazardsOf(inspection.inspectionId);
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
    final h = _hazards.where((h) => h.hazardId == hazardId).firstOrNull;
    if (h == null) return;
    h.imageBox = [for (final v in box) v.clamp(0.0, 1.0)];
    await _db.saveHazard(h);
    notifyListeners();
  }

  /// Puts a hand-moved hazard marker back on its AI-detected anchor.
  Future<void> resetHazardPosition(String hazardId) async {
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
  Future<({List<DetectedHazard> hazards, String source})> _detectHazards(
      String roomLabel, Uint8List imageBytes) async {
    final ai = aiVisionService;
    final detected = await ai.analyseRoomImage(
      roomType: roomLabel,
      imageBytes: imageBytes,
    );
    lastAiFailure = ai.lastFailure;
    if (hasLiveAiKey && ai.lastSource == 'offline-demo') {
      throw AiAnalysisException(
          '$liveAiProviderName could not analyse the photo: '
          '${ai.lastFailure ?? 'unknown error'}');
    }
    return (hazards: detected, source: ai.lastSource);
  }

  Future<Inspection> runInspection({
    required String roomLabel,
    required Uint8List imageBytes,
  }) async {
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
    );
    await _db.saveInspection(inspection);
    _inspections.add(inspection);

    await _storeDetection(inspection, detection.hazards);
    notifyListeners();
    return inspection;
  }

  /// Runs hazard detection again on an existing inspection's photo (e.g.
  /// one analysed offline before an API key was added) and replaces its
  /// hazards and Safety Score with the new result.
  Future<void> reanalyseInspection(String inspectionId) async {
    final inspection =
        _inspections.where((i) => i.inspectionId == inspectionId).firstOrNull;
    if (inspection == null || inspection.imageBase64.isEmpty) return;
    final detection = await _detectHazards(
        inspection.roomLabel, base64Decode(inspection.imageBase64));

    for (final h in _hazards.where((h) => h.inspectionId == inspectionId).toList()) {
      await _db.deleteHazard(h.hazardId);
    }
    _hazards.removeWhere((h) => h.inspectionId == inspectionId);
    for (final s in _scores.where((s) => s.inspectionId == inspectionId).toList()) {
      await _db.deleteSafetyScore(s.scoreId);
    }
    _scores.removeWhere((s) => s.inspectionId == inspectionId);

    inspection.analysedBy = detection.source;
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
      _hazards.addAll(hazards);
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
    _scores.add(record);

    for (final h in hazards.where((h) => h.severity == HazardSeverity.critical)) {
      final alert = HgAlert(
        alertId: _uuid.v4(),
        householdId: householdId,
        source: 'AI Safety Inspector',
        message: 'Critical hazard detected in $roomLabel: ${h.type}.',
        severity: HazardSeverity.critical,
      );
      await _db.saveAlert(alert);
      _alerts.add(alert);
    }
  }

  /// Deletes an inspection together with everything it produced: its
  /// hazards (including any already placed as markers on the floor
  /// plan -- hazardsForRoom reads straight from the live `_hazards`
  /// list, so removing them here makes the markers disappear too) and
  /// its safety score record, so the household score no longer counts
  /// a reading that no longer exists.
  Future<void> deleteInspection(String inspectionId) async {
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
    _appliances.add(appliance);

    final reminder = Reminder(
      reminderId: _uuid.v4(),
      applianceId: appliance.applianceId,
      householdId: householdId,
      dueDate: DateTime.now().add(const Duration(days: 180)),
      status: ReminderStatus.upcoming,
      notes: 'Routine maintenance / safety check.',
    );
    await _db.saveReminder(reminder);
    _reminders.add(reminder);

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
    if (existing == null) _reminders.add(reminder);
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
    await _db.deleteAppliance(applianceId);
    _appliances.removeWhere((a) => a.applianceId == applianceId);

    final reminder = reminderOf(applianceId);
    if (reminder != null) {
      await _db.deleteReminder(reminder.reminderId);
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
    _floorPlans.add(plan);

    await _db.saveRoomsBatch(rooms);
    _rooms.addAll(rooms);

    await _relinkHazards(rooms);

    notifyListeners();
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
    _rooms.add(room);
    notifyListeners();
  }

  Future<void> deleteRoom(String roomId) async {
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
    final plan = currentFloorPlan;
    if (plan == null) return;
    plan.exitRoomId = roomId;
    await _db.saveFloorPlan(plan);
    notifyListeners();
  }

  // ---------------------------------------------------------- Furniture
  Future<void> addFurniture(String roomId, String icon,
      {double relX = 0.5, double relY = 0.5}) async {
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
    final room = currentRooms.where((r) => r.roomId == roomId).firstOrNull;
    if (room == null) return;
    final f = room.furniture.where((f) => f.furnitureId == furnitureId).firstOrNull;
    if (f == null) return;
    f.size = size.clamp(12.0, 56.0);
    await _db.saveRoom(room);
    notifyListeners();
  }

  Future<void> deleteFurniture(String roomId, String furnitureId) async {
    final room = currentRooms.where((r) => r.roomId == roomId).firstOrNull;
    if (room == null) return;
    room.furniture.removeWhere((f) => f.furnitureId == furnitureId);
    await _db.saveRoom(room);
    notifyListeners();
  }

  // -------------------------------------------------------------- Doors
  Future<void> addDoor(String roomAId, String? roomBId) async {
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
    final plan = currentFloorPlan;
    if (plan == null) return;
    final door = plan.doors.where((d) => d.doorId == doorId).firstOrNull;
    if (door == null) return;
    door.t = t.clamp(0.0, 1.0);
    await _db.saveFloorPlan(plan);
    notifyListeners();
  }

  Future<void> deleteDoor(String doorId) async {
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

  Map<String, List<String>> get routesToExit {
    final rooms = currentRooms;
    final exitId = effectiveExitRoomId;
    if (exitId == null || rooms.isEmpty) return {};
    return EscapeRouteService.allRoutesToExit(rooms, exitId,
        doors: currentFloorPlan?.doors ?? const []);
  }

  Future<void> generateEscapeRoute() async {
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
    _escapePlans.add(newEscapePlan);
    notifyListeners();
  }

  Future<void> clearEscapeRoute() async {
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

    final existingUser = await _db.findUserByEmail(normalised);
    final member = FamilyGroupMember(
      memberId: _uuid.v4(),
      groupId: group.groupId,
      userId: existingUser?.userId,
      invitedName: name.trim(),
      invitedEmail: normalised,
      isPending: existingUser == null,
    );
    await _db.saveFamilyMember(member);
    _members.add(member);

    // An existing account gets VIEW access to this household immediately;
    // their own household (and everyone else's) is untouched -- Family
    // Group membership is additive, never a replacement (Use Case 4.3.15).
    if (existingUser != null) {
      await _db.grantHouseholdAccess(group.ownerId, existingUser.userId);
      _userCache[existingUser.userId] = existingUser;
    }

    notifyListeners();
    return null;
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

  Future<void> addSoundAlert(String label, double confidence) async {
    final alert = HgAlert(
      alertId: _uuid.v4(),
      householdId: householdId,
      source: 'Sound Guardian',
      message: '$label detected (${(confidence * 100).round()}% confidence).',
      severity: HazardSeverity.critical,
    );
    await _db.saveAlert(alert);
    _alerts.add(alert);
    notifyListeners();
  }

  void toggleSoundGuardian(bool enabled) {
    soundGuardianEnabled = enabled;
    if (enabled) {
      soundGuardianService.start((c) => addSoundAlert(c.label, c.confidence));
    } else {
      soundGuardianService.stop();
    }
    notifyListeners();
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
