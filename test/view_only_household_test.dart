// Family members VIEW a household they joined; only its owner may change
// it (the same split firestore.rules enforces on the server). Also: an
// invitation carries the inviter's name and email, so the invited person
// never needs to read the owner's private profile.

import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/providers/app_state.dart';
import 'package:homeguard_ai/screens/family/family_group_screen.dart' show memberDisplayName;
import 'package:homeguard_ai/services/firestore_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeUser implements User {
  static bool deleted = false;
  static String? wrongPassword;
  static bool verified = true;
  static String? newPassword;
  @override
  String get uid => 'me';
  @override
  bool get emailVerified => verified;
  @override
  Future<void> reload() async {}
  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async => 'token';
  @override
  Future<void> updatePassword(String newPassword) async => _FakeUser.newPassword = newPassword;
  @override
  Future<UserCredential> reauthenticateWithCredential(AuthCredential credential) async {
    if (credential is EmailAuthCredential && credential.password == wrongPassword) {
      throw FirebaseAuthException(code: 'wrong-password');
    }
    return _FakeCred();
  }
  @override
  Future<void> delete() async => deleted = true;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeCred implements UserCredential {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeAuth implements FirebaseAuth {
  final resetSentTo = <String>[];
  @override
  User? get currentUser => _FakeUser();
  @override
  Future<void> sendPasswordResetEmail({required String email, ActionCodeSettings? actionCodeSettings}) async =>
      resetSentTo.add(email);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// "me" has joined the household of "owner1". The owner's profile is
/// private to "me" until loaded through the household (as the rules allow);
/// every write is recorded.
class _FakeDb implements FirestoreService {
  final List<FamilyGroupMember> pendingInvites;
  final writes = <String>[];
  final savedMembers = <FamilyGroupMember>[];
  final grants = <String, bool>{};

  /// My membership of owner1's household, and whether owner1 lets me edit.
  final bool myCanEdit;
  /// Members of my own household (for the owner-side tests).
  final List<FamilyGroupMember> myMembers;
  _FakeDb(
      {this.pendingInvites = const [],
      this.myCanEdit = false,
      this.myMembers = const [],
      this.myInspections = const [],
      this.myHazards = const [],
      this.myScores = const []});

  @override
  Future<HgUser?> loadUser(String userId) async {
    if (userId == 'me') {
      return HgUser(
          userId: 'me', name: 'Me', email: 'me@x.com', role: UserRole.homeowner, householdId: 'me');
    }
    if (userId == 'mum') {
      return HgUser(
          userId: 'mum', name: 'Mum (real name)', email: 'mum@x.com', role: UserRole.homeowner, householdId: 'mum');
    }
    if (userId == 'owner1') {
      return HgUser(
          userId: 'owner1', name: 'Owner', email: 'o@x.com', role: UserRole.homeowner, householdId: 'owner1');
    }
    throw Exception('permission-denied');
  }

  @override
  Future<List<String>> loadJoinedHouseholdIds(String memberUserId) async => ['owner1'];
  @override
  Future<FamilyGroup?> loadFamilyGroupByOwner(String ownerId) async => switch (ownerId) {
        'owner1' => FamilyGroup(groupId: 'g-owner1', ownerId: 'owner1'),
        'me' when myMembers.isNotEmpty => FamilyGroup(groupId: 'g-me', ownerId: 'me'),
        _ => null,
      };
  /// Live roster updates, as Firestore would push them.
  final membersLive = StreamController<List<Map<String, dynamic>>>.broadcast();
  @override
  Stream<List<Map<String, dynamic>>> watchFamilyMembers(String groupId) => membersLive.stream;
  @override
  Future<List<FamilyGroupMember>> loadFamilyMembers(String groupId) async => groupId == 'g-owner1'
      ? [
          FamilyGroupMember(
              memberId: 'mine', groupId: groupId, userId: 'me', invitedName: 'Me',
              invitedEmail: 'me@x.com', canEdit: myCanEdit),
        ]
      : [...myMembers];
  @override
  Future<void> grantHouseholdAccess(String householdId, String memberUserId,
          {String? memberId, bool canEdit = false}) async =>
      grants['${householdId}_$memberUserId'] = canEdit;
  @override
  Future<FamilyGroup?> loadFamilyGroupById(String groupId) async =>
      FamilyGroup(groupId: groupId, ownerId: groupId == 'g-owner1' ? 'owner1' : 'inviter');
  @override
  Future<List<FamilyGroupMember>> findPendingInvites(String email) async => pendingInvites;
  @override
  Future<List<FamilyGroupMember>> loadMyMemberships(String memberUserId) async => [
        FamilyGroupMember(memberId: 'mine', groupId: 'g-owner1', userId: 'me', invitedName: 'Me',
            invitedEmail: 'me@x.com'),
      ];
  final deleted = <String>[];
  @override
  Future<void> deleteFamilyMember(String memberId) async => deleted.add('member:$memberId');
  @override
  Future<void> revokeHouseholdAccess(String householdId, String memberUserId) async =>
      deleted.add('access:${householdId}_$memberUserId');
  @override
  Future<void> deleteFamilyGroup(String groupId) async => deleted.add('group:$groupId');
  @override
  Future<void> deleteHouseholdData(String householdId) async => deleted.add('household:$householdId');
  @override
  Future<void> deleteUserProfile(String userId) async => deleted.add('user:$userId');
  @override
  Future<void> saveFamilyMember(FamilyGroupMember member) async => savedMembers.add(member);
  /// Field-level member updates, by member id (merged like Firestore's update()).
  final memberUpdates = <String, Map<String, Object?>>{};
  @override
  Future<void> updateFamilyMember(String memberId, Map<String, Object?> fields) async =>
      memberUpdates[memberId] = {...?memberUpdates[memberId], ...fields};
  @override
  Future<void> saveFamilyGroup(FamilyGroup group) async {}
  @override
  // A little slower than the family group, as over a real network: the
  // household data finishes loading after the roster watch has started.
  Future<List<FloorPlan>> loadFloorPlans(String householdId) =>
      Future.delayed(const Duration(milliseconds: 20), () => <FloorPlan>[]);
  @override
  Future<List<Room>> loadRooms(String householdId) async => [];
  @override
  Future<List<EscapePlan>> loadEscapePlans(String householdId) async => [];
  @override
  Future<List<Inspection>> loadInspections(String householdId) async =>
      householdId == 'me' ? [...myInspections] : [];
  final List<Inspection> myInspections;
  final List<Hazard> myHazards;
  final List<SafetyScoreRecord> myScores;
  final savedScores = <SafetyScoreRecord>[];
  @override
  Future<void> saveSafetyScore(SafetyScoreRecord r) async => savedScores.add(r);
  @override
  Future<void> saveHazard(Hazard h) async {}
  /// Live sync streams, so a test can make the server refuse them.
  final syncStreams = <String, StreamController<List<Map<String, dynamic>>>>{};
  @override
  Stream<List<Map<String, dynamic>>> watchHousehold(String collection, String householdId) =>
      (syncStreams['$collection/$householdId'] ??= StreamController.broadcast()).stream;
  @override
  Future<List<Hazard>> loadHazards(String householdId) async =>
      householdId == 'me' ? [...myHazards] : [];
  @override
  Future<List<SafetyScoreRecord>> loadSafetyScores(String householdId) async =>
      householdId == 'me' ? [...myScores] : [];
  @override
  Future<List<Appliance>> loadAppliances(String householdId) async => [];
  @override
  Future<List<Reminder>> loadReminders(String householdId) async => [];
  @override
  Future<List<HgAlert>> loadAlerts(String householdId) async => [];
  @override
  dynamic noSuchMethod(Invocation i) {
    writes.add(i.memberName.toString());
    return Future<void>.value();
  }
}

final _jpeg = Uint8List.fromList([
  0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, ...List.filled(14, 0), //
  0xFF, 0xC0, 0x00, 0x11, 0x08, 0x02, 0x58, 0x03, 0x20, 0x03, ...List.filled(9, 0),
]);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('your own household is editable; a joined one is view only', () async {
    final db = _FakeDb();
    final app = AppState(auth: _FakeAuth(), firestoreService: db);
    await app.bootstrap();
    expect(app.canEditHousehold, isTrue);

    await app.switchHousehold('owner1');
    expect(app.canEditHousehold, isFalse);
    db.writes.clear();

    await expectLater(app.runInspection(roomLabel: 'Kitchen', imageBytes: _jpeg),
        throwsA(isA<ViewOnlyHouseholdException>()));
    await expectLater(
        app.registerAppliance(
            roomLabel: 'Kitchen',
            manualBrand: 'B',
            manualModel: 'M',
            category: 'Fan',
            purchaseDate: DateTime(2025),
            estimatedLifespanYears: 8),
        throwsA(isA<ViewOnlyHouseholdException>()));
    await expectLater(app.addRoom('Bedroom'), throwsA(isA<ViewOnlyHouseholdException>()));
    await expectLater(app.generateEscapeRoute(), throwsA(isA<ViewOnlyHouseholdException>()));
    expect(db.writes.where((w) => w.contains('save') || w.contains('delete')), isEmpty);

    await app.switchHousehold('me');
    expect(app.canEditHousehold, isTrue);
  });

  test('an invitation names who sent it, without reading their profile', () async {
    final db = _FakeDb(pendingInvites: [
      FamilyGroupMember(
        memberId: 'm1',
        groupId: 'g1',
        invitedName: 'Me',
        invitedEmail: 'me@x.com',
        isPending: true,
        invitedByName: 'Amber',
        invitedByEmail: 'amber@x.com',
      ),
    ]);
    final app = AppState(auth: _FakeAuth(), firestoreService: db);
    await app.bootstrap();
    // loadUser('inviter') would be refused; the invitation still reads well.
    expect(app.invitesForMe.single.fromName, 'Amber');
    expect(app.invitesForMe.single.fromEmail, 'amber@x.com');
  });

  test('sending an invitation stores the inviter on it', () async {
    final db = _FakeDb();
    final app = AppState(auth: _FakeAuth(), firestoreService: db);
    await app.bootstrap();
    await app.inviteFamilyMember(name: 'Mum', email: 'Mum@Example.com');
    final m = db.savedMembers.single;
    expect(m.invitedEmail, 'mum@example.com');
    expect(m.invitedByName, 'Me');
    expect(m.invitedByEmail, 'me@x.com');
    final round = FamilyGroupMember.fromJson(m.toJson());
    expect(round.invitedByName, 'Me');
    expect(round.invitedByEmail, 'me@x.com');
  });

  test('a member the owner set to "Can edit" may edit the household', () async {
    final db = _FakeDb(myCanEdit: true);
    final app = AppState(auth: _FakeAuth(), firestoreService: db);
    await app.bootstrap();
    await app.switchHousehold('owner1');
    expect(app.canEditHousehold, isTrue);
    await app.addRoom('Bedroom'); // no ViewOnlyHouseholdException
  });

  test('the owner switches a member between view only and can edit', () async {
    final member = FamilyGroupMember(
        memberId: 'm1', groupId: 'g-me', userId: 'mum', invitedName: 'Mum',
        invitedEmail: 'mum@x.com');
    final db = _FakeDb(myMembers: [member]);
    final app = AppState(auth: _FakeAuth(), firestoreService: db);
    await app.bootstrap();
    expect(app.familyMembers.single.canEdit, isFalse);

    await app.setMemberCanEdit('m1', true);
    expect(app.familyMembers.single.canEdit, isTrue);
    // Only canEdit is written, so a roster that is out of date can't put a
    // member who has accepted back to "pending".
    expect(db.memberUpdates['m1'], {'canEdit': true});
    expect(db.savedMembers, isEmpty);
    expect(db.grants['me_mum'], isTrue);

    await app.setMemberCanEdit('m1', false);
    expect(db.grants['me_mum'], isFalse);
    expect(db.memberUpdates['m1'], {'canEdit': false});
  });

  test('the owner sees a member join from another device without reopening the app', () async {
    FamilyGroupMember mum({required bool pending}) => FamilyGroupMember(
        memberId: 'm1', groupId: 'g-me', userId: pending ? null : 'mum',
        invitedName: 'Mum', invitedEmail: 'mum@x.com', isPending: pending);
    final db = _FakeDb(myMembers: [mum(pending: true)]);
    final app = AppState(auth: _FakeAuth(), firestoreService: db);
    await app.bootstrap();
    expect(app.familyMembers.single.isPending, isTrue);

    // Mum accepts on her own device: Firestore pushes the roster again.
    db.myMembers[0] = mum(pending: false);
    db.membersLive.add([db.myMembers[0].toJson()]); // first snapshot (already loaded)
    db.membersLive.add([db.myMembers[0].toJson()]); // the change
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(app.familyMembers.single.isPending, isFalse);
    await db.membersLive.close();
  });

  test('Forgot password sends a reset email to the address typed', () async {
    final auth = _FakeAuth();
    final app = AppState(auth: auth, firestoreService: _FakeDb());
    expect(await app.sendPasswordReset('  Me@X.com '), isNull);
    expect(auth.resetSentTo, ['me@x.com']);
    expect(await app.sendPasswordReset('not-an-email'), isNotNull);
    expect(auth.resetSentTo, hasLength(1));
  });

  test('a member leaves a household they joined and returns to their own', () async {
    final db = _FakeDb();
    final app = AppState(auth: _FakeAuth(), firestoreService: db);
    await app.bootstrap();
    expect(await app.leaveCurrentHousehold(), isNotNull); // can't leave your own
    await app.switchHousehold('owner1');
    expect(await app.leaveCurrentHousehold(), isNull);
    expect(db.deleted, containsAll(['access:owner1_me', 'member:mine']));
    expect(app.householdId, 'me');
  });

  test('deleting the account asks for the password, then removes everything', () async {
    _FakeUser.deleted = false;
    _FakeUser.wrongPassword = 'wrong';
    final mum = FamilyGroupMember(
        memberId: 'm1', groupId: 'g-me', userId: 'mum', invitedName: 'Mum', invitedEmail: 'mum@x.com');
    final db = _FakeDb(myMembers: [mum]);
    final app = AppState(auth: _FakeAuth(), firestoreService: db);
    await app.bootstrap();

    expect(await app.deleteAccount('wrong'), isNotNull);
    expect(db.deleted, isEmpty);
    expect(_FakeUser.deleted, isFalse);

    expect(await app.deleteAccount('right'), isNull);
    expect(db.deleted, [
      'access:owner1_me', 'member:mine', // left the household I joined
      'access:me_mum', 'member:m1', 'group:g-me', // my group: members lose access
      'household:me', 'user:me', // my data and profile
    ]);
    expect(_FakeUser.deleted, isTrue); // the sign-in goes last
    expect(app.currentUser, isNull);
  });

  test('invitations stay hidden until the email is confirmed', () async {
    _FakeUser.verified = false;
    addTearDown(() => _FakeUser.verified = true);
    final db = _FakeDb(pendingInvites: [
      FamilyGroupMember(memberId: 'm1', groupId: 'g1', invitedName: 'Me', invitedEmail: 'me@x.com',
          isPending: true, invitedByName: 'Amber'),
    ]);
    final app = AppState(auth: _FakeAuth(), firestoreService: db);
    await app.bootstrap();
    expect(app.emailVerified, isFalse);
    expect(app.invitesForMe, isEmpty);

    _FakeUser.verified = true; // the user clicked the link
    expect(await app.refreshEmailVerified(), isTrue);
    expect(app.invitesForMe.single.fromName, 'Amber');
  });

  test('when the owner removes you, you are told and taken back home', () async {
    final db = _FakeDb();
    final app = AppState(auth: _FakeAuth(), firestoreService: db);
    await app.bootstrap();
    await app.switchHousehold('owner1');
    expect(app.householdId, 'owner1');

    db.syncStreams['alerts/owner1']!
        .addError(Exception('[cloud_firestore/permission-denied] Missing or insufficient permissions.'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(app.householdId, 'me');
    expect(app.notice, contains('no longer have access'));
  });

  test('marking a hazard as fixed raises the score; undo lowers it again', () async {
    final hazard = Hazard(
        hazardId: 'h1', inspectionId: 'i1', householdId: 'me', type: 'Lamp close to bedding',
        severity: HazardSeverity.high, description: '', recommendation: '');
    final db = _FakeDb(
      myInspections: [Inspection(inspectionId: 'i1', householdId: 'me', createdByUserId: 'me', roomLabel: 'Bedroom', imageBase64: '')],
      myHazards: [hazard],
      myScores: [SafetyScoreRecord(scoreId: 's1', inspectionId: 'i1', householdId: 'me', score: 84,
          riskLevel: 'Good', breakdown: ['-16 pts'])],
    );
    final app = AppState(auth: _FakeAuth(), firestoreService: db);
    await app.bootstrap();

    await app.setHazardFixed('h1', true);
    expect(app.hazardsOf('i1').single.isFixed, isTrue);
    expect(app.scoreOf('i1')!.score, 100);
    expect(db.savedScores.last.breakdown.single, contains('marked as fixed'));

    await app.setHazardFixed('h1', false);
    expect(app.scoreOf('i1')!.score, 84);
    expect(Hazard.fromJson((hazard..fixedAt = DateTime(2026, 12, 22)).toJson()).isFixed, isTrue);
  });

  test('changing the password checks the current one first', () async {
    _FakeUser.wrongPassword = 'old-wrong';
    _FakeUser.newPassword = null;
    final app = AppState(auth: _FakeAuth(), firestoreService: _FakeDb());
    await app.bootstrap();
    expect(await app.changePassword('old-wrong', 'newpass1'), contains('incorrect'));
    expect(_FakeUser.newPassword, isNull);
    expect(await app.changePassword('old-right', 'newpass1'), isNull);
    expect(_FakeUser.newPassword, 'newpass1');
  });

  test('the member list shows a member\'s real name once they have joined', () async {
    final joined = FamilyGroupMember(
        memberId: 'm1', groupId: 'g-me', userId: 'mum', invitedName: 'M', invitedEmail: 'mum@x.com');
    final pending = FamilyGroupMember(
        memberId: 'm2', groupId: 'g-me', invitedName: 'Dad', invitedEmail: 'dad@x.com', isPending: true);
    final app = AppState(auth: _FakeAuth(), firestoreService: _FakeDb(myMembers: [joined, pending]));
    await app.bootstrap();
    expect(memberDisplayName(app, joined), 'Mum (real name)');
    expect(memberDisplayName(app, pending), 'Dad');
  });
}
