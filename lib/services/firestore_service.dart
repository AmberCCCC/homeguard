// Cloud Firestore data-access layer (Section 2.3.2 / System Architecture
// Diagram, Section 4.4). Every method here maps 1:1 onto one of the ERD
// entities in Section 4.5 and its corresponding top-level Firestore
// collection. AppState (lib/providers/app_state.dart) is the only class
// that talks to this service -- no screen touches Firestore directly.
//
// Collections are flat and household-scoped via a denormalised
// `householdId` field (see the note at the top of lib/models/models.dart)
// so every "load household's X" call is a single `where` query with no
// joins and no composite index requirements.

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/models.dart';

class FirestoreService {
  final FirebaseFirestore _db;
  FirestoreService({FirebaseFirestore? firestore})
      : _db = firestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _users => _db.collection('users');
  CollectionReference<Map<String, dynamic>> get _familyGroups =>
      _db.collection('familyGroups');
  CollectionReference<Map<String, dynamic>> get _familyMembers =>
      _db.collection('familyGroupMembers');
  CollectionReference<Map<String, dynamic>> get _floorPlans =>
      _db.collection('floorPlans');
  CollectionReference<Map<String, dynamic>> get _rooms => _db.collection('rooms');
  CollectionReference<Map<String, dynamic>> get _escapePlans =>
      _db.collection('escapePlans');
  CollectionReference<Map<String, dynamic>> get _inspections =>
      _db.collection('inspections');
  CollectionReference<Map<String, dynamic>> get _hazards => _db.collection('hazards');
  CollectionReference<Map<String, dynamic>> get _safetyScores =>
      _db.collection('safetyScores');
  CollectionReference<Map<String, dynamic>> get _appliances =>
      _db.collection('appliances');
  CollectionReference<Map<String, dynamic>> get _reminders =>
      _db.collection('reminders');
  CollectionReference<Map<String, dynamic>> get _alerts => _db.collection('alerts');

  Future<void> _batchSet(
    CollectionReference<Map<String, dynamic>> col,
    List<MapEntry<String, Map<String, dynamic>>> docs,
  ) async {
    final batch = _db.batch();
    for (final d in docs) {
      batch.set(col.doc(d.key), d.value);
    }
    await batch.commit();
  }

  // ---------------------------------------------------------------- Users
  Future<HgUser?> loadUser(String userId) async {
    final doc = await _users.doc(userId).get();
    if (!doc.exists) return null;
    return HgUser.fromJson(doc.data()!);
  }

  Future<void> saveUser(HgUser user) => _users.doc(user.userId).set(user.toJson());

  Future<HgUser?> findUserByEmail(String email) async {
    final q = await _users.where('email', isEqualTo: email).limit(1).get();
    if (q.docs.isEmpty) return null;
    return HgUser.fromJson(q.docs.first.data());
  }

  Future<bool> emailExists(String email) async {
    final q = await _users.where('email', isEqualTo: email).limit(1).get();
    return q.docs.isNotEmpty;
  }

  // ---------------------------------------------------- Family group
  Future<FamilyGroup?> loadFamilyGroupByOwner(String ownerId) async {
    final q = await _familyGroups.where('ownerId', isEqualTo: ownerId).limit(1).get();
    if (q.docs.isEmpty) return null;
    return FamilyGroup.fromJson(q.docs.first.data());
  }

  Future<void> saveFamilyGroup(FamilyGroup group) =>
      _familyGroups.doc(group.groupId).set(group.toJson());

  Future<FamilyGroup?> loadFamilyGroupById(String groupId) async {
    final doc = await _familyGroups.doc(groupId).get();
    if (!doc.exists) return null;
    return FamilyGroup.fromJson(doc.data()!);
  }

  Future<List<FamilyGroupMember>> loadFamilyMembers(String groupId) async {
    final q = await _familyMembers.where('groupId', isEqualTo: groupId).get();
    return q.docs.map((d) => FamilyGroupMember.fromJson(d.data())).toList();
  }

  Future<FamilyGroupMember?> findPendingInvite(String email) async {
    final q = await _familyMembers
        .where('invitedEmail', isEqualTo: email)
        .where('isPending', isEqualTo: true)
        .limit(1)
        .get();
    if (q.docs.isEmpty) return null;
    return FamilyGroupMember.fromJson(q.docs.first.data());
  }

  Future<void> saveFamilyMember(FamilyGroupMember member) =>
      _familyMembers.doc(member.memberId).set(member.toJson());

  /// Changes only [fields] of a member record, so a copy of the roster
  /// that is out of date can never put back old values (for example turn
  /// an accepted member back into a pending invitation).
  Future<void> updateFamilyMember(String memberId, Map<String, Object?> fields) =>
      _familyMembers.doc(memberId).update(fields);

  /// One member record by id, or null.
  Future<FamilyGroupMember?> loadFamilyMember(String memberId) async {
    final d = await _familyMembers.doc(memberId).get();
    return d.exists ? FamilyGroupMember.fromJson(d.data()!) : null;
  }

  Future<void> deleteFamilyMember(String memberId) =>
      _familyMembers.doc(memberId).delete();

  // A deterministic-ID side table purely for Firestore security rules,
  // which can check "does this exact document exist" but can't run a
  // where-query -- it can't otherwise tell whether a joined member
  // (listed by a random-id doc in familyGroupMembers) may read a given
  // household's data. The app-level "which households can I view"
  // listing below queries familyGroupMembers directly instead; this
  // collection exists only so household-scoped collections' security
  // rules can grant access to a household a user has joined, on top of
  // their own (see firestore.rules' householdAccessExists()).
  CollectionReference<Map<String, dynamic>> get _householdAccess =>
      _db.collection('householdAccess');

  /// [memberId]: the accepted familyGroupMembers doc that justifies the
  /// grant (lets the member write it themselves -- see firestore.rules).
  /// [canEdit]: whether the owner lets this member edit (firestore.rules).
  Future<void> grantHouseholdAccess(String householdId, String memberUserId,
          {String? memberId, bool canEdit = false}) =>
      _householdAccess.doc('${householdId}_$memberUserId').set({
        'householdId': householdId,
        'memberUserId': memberUserId,
        'memberId': ?memberId,
        'canEdit': canEdit,
      });

  /// Invitations waiting for [email] to accept or decline.
  Future<List<FamilyGroupMember>> findPendingInvites(String email) async {
    final q = await _familyMembers
        .where('invitedEmail', isEqualTo: email)
        .where('isPending', isEqualTo: true)
        .get();
    return [for (final d in q.docs) FamilyGroupMember.fromJson(d.data())];
  }

  /// [findPendingInvites], live.
  Stream<List<FamilyGroupMember>> watchPendingInvites(String email) => _familyMembers
      .where('invitedEmail', isEqualTo: email)
      .where('isPending', isEqualTo: true)
      .snapshots()
      .map((q) => [for (final d in q.docs) FamilyGroupMember.fromJson(d.data())]);

  /// Every accepted membership of [memberUserId] in other households.
  Future<List<FamilyGroupMember>> loadMyMemberships(String memberUserId) async {
    final q = await _familyMembers.where('userId', isEqualTo: memberUserId).get();
    return [for (final d in q.docs) FamilyGroupMember.fromJson(d.data())];
  }

  /// Deletes every document of household [householdId] in every
  /// household-scoped collection (account deletion).
  Future<void> deleteHouseholdData(String householdId) async {
    for (final c in const [
      'floorPlans', 'rooms', 'escapePlans', 'inspections', 'hazards',
      'safetyScores', 'appliances', 'reminders', 'alerts',
    ]) {
      final q = await _db.collection(c).where('householdId', isEqualTo: householdId).get();
      for (var i = 0; i < q.docs.length; i += 400) {
        final batch = _db.batch();
        for (final d in q.docs.skip(i).take(400)) {
          batch.delete(d.reference);
        }
        await batch.commit();
      }
    }
  }

  Future<void> deleteFamilyGroup(String groupId) => _familyGroups.doc(groupId).delete();

  Future<void> deleteUserProfile(String userId) => _users.doc(userId).delete();

  Future<void> revokeHouseholdAccess(String householdId, String memberUserId) =>
      _householdAccess.doc('${householdId}_$memberUserId').delete();

  /// Every household (besides the caller's own) that [memberUserId] has
  /// been granted view access to by joining its owner's Family Group.
  Future<List<String>> loadJoinedHouseholdIds(String memberUserId) async {
    final q = await _familyMembers
        .where('userId', isEqualTo: memberUserId)
        .where('isPending', isEqualTo: false)
        .get();
    final groupIds = q.docs
        .map((d) => FamilyGroupMember.fromJson(d.data()).groupId)
        .toSet();
    if (groupIds.isEmpty) return [];
    final groups = await Future.wait(groupIds.map(loadFamilyGroupById));
    return groups.whereType<FamilyGroup>().map((g) => g.ownerId).toList();
  }

  // ---------------------------------------------------- Live sync
  /// Every document of [householdId] in [collection], re-emitted whenever
  /// any of them changes on any device (and right away with the current
  /// contents). This is what keeps the phone and the computer in step.
  Stream<List<Map<String, dynamic>>> watchHousehold(String collection, String householdId) =>
      _db
          .collection(collection)
          .where('householdId', isEqualTo: householdId)
          .snapshots()
          .map((q) => [for (final d in q.docs) d.data()]);

  /// The member roster of a Family Group, live.
  Stream<List<Map<String, dynamic>>> watchFamilyMembers(String groupId) => _familyMembers
      .where('groupId', isEqualTo: groupId)
      .snapshots()
      .map((q) => [for (final d in q.docs) d.data()]);

  // ---------------------------------------------------- Floor plan / rooms
  Future<List<FloorPlan>> loadFloorPlans(String householdId) async {
    final q = await _floorPlans.where('householdId', isEqualTo: householdId).get();
    return q.docs.map((d) => FloorPlan.fromJson(d.data())).toList();
  }

  Future<void> saveFloorPlan(FloorPlan plan) =>
      _floorPlans.doc(plan.planId).set(plan.toJson());

  Future<void> deleteFloorPlan(String planId) => _floorPlans.doc(planId).delete();

  Future<List<Room>> loadRooms(String householdId) async {
    final q = await _rooms.where('householdId', isEqualTo: householdId).get();
    return q.docs.map((d) => Room.fromJson(d.data())).toList();
  }

  Future<void> saveRoom(Room room) => _rooms.doc(room.roomId).set(room.toJson());

  Future<void> saveRoomsBatch(List<Room> rooms) => _batchSet(
      _rooms, rooms.map((r) => MapEntry(r.roomId, r.toJson())).toList());

  Future<void> deleteRoom(String roomId) => _rooms.doc(roomId).delete();

  Future<List<EscapePlan>> loadEscapePlans(String householdId) async {
    final q = await _escapePlans.where('householdId', isEqualTo: householdId).get();
    return q.docs.map((d) => EscapePlan.fromJson(d.data())).toList();
  }

  Future<void> saveEscapePlan(EscapePlan plan) =>
      _escapePlans.doc(plan.escapePlanId).set(plan.toJson());

  Future<void> deleteEscapePlan(String escapePlanId) =>
      _escapePlans.doc(escapePlanId).delete();

  // ------------------------------------------- Inspections / hazards / score
  Future<List<Inspection>> loadInspections(String householdId) async {
    final q = await _inspections.where('householdId', isEqualTo: householdId).get();
    return q.docs.map((d) => Inspection.fromJson(d.data())).toList();
  }

  Future<void> saveInspection(Inspection inspection) =>
      _inspections.doc(inspection.inspectionId).set(inspection.toJson());

  Future<void> deleteInspection(String inspectionId) =>
      _inspections.doc(inspectionId).delete();

  Future<List<Hazard>> loadHazards(String householdId) async {
    final q = await _hazards.where('householdId', isEqualTo: householdId).get();
    return q.docs.map((d) => Hazard.fromJson(d.data())).toList();
  }

  Future<void> saveHazardsBatch(List<Hazard> hazards) => _batchSet(
      _hazards, hazards.map((h) => MapEntry(h.hazardId, h.toJson())).toList());

  Future<void> saveHazard(Hazard hazard) =>
      _hazards.doc(hazard.hazardId).set(hazard.toJson());

  Future<void> deleteHazard(String hazardId) => _hazards.doc(hazardId).delete();

  Future<List<SafetyScoreRecord>> loadSafetyScores(String householdId) async {
    final q = await _safetyScores.where('householdId', isEqualTo: householdId).get();
    return q.docs.map((d) => SafetyScoreRecord.fromJson(d.data())).toList();
  }

  Future<void> saveSafetyScore(SafetyScoreRecord score) =>
      _safetyScores.doc(score.scoreId).set(score.toJson());

  Future<void> deleteSafetyScore(String scoreId) =>
      _safetyScores.doc(scoreId).delete();

  // --------------------------------------------------- Appliances / reminders
  Future<List<Appliance>> loadAppliances(String householdId) async {
    final q = await _appliances.where('householdId', isEqualTo: householdId).get();
    return q.docs.map((d) => Appliance.fromJson(d.data())).toList();
  }

  Future<void> saveAppliance(Appliance appliance) =>
      _appliances.doc(appliance.applianceId).set(appliance.toJson());

  Future<void> deleteAppliance(String applianceId) =>
      _appliances.doc(applianceId).delete();

  Future<List<Reminder>> loadReminders(String householdId) async {
    final q = await _reminders.where('householdId', isEqualTo: householdId).get();
    return q.docs.map((d) => Reminder.fromJson(d.data())).toList();
  }

  Future<void> saveReminder(Reminder reminder) =>
      _reminders.doc(reminder.reminderId).set(reminder.toJson());

  Future<void> deleteReminder(String reminderId) =>
      _reminders.doc(reminderId).delete();

  // ------------------------------------------------------------- Alerts
  Future<List<HgAlert>> loadAlerts(String householdId) async {
    final q = await _alerts.where('householdId', isEqualTo: householdId).get();
    return q.docs.map((d) => HgAlert.fromJson(d.data())).toList();
  }

  Future<void> saveAlert(HgAlert alert) => _alerts.doc(alert.alertId).set(alert.toJson());

  Future<void> saveAlertsBatch(List<HgAlert> alerts) => _batchSet(
      _alerts, alerts.map((a) => MapEntry(a.alertId, a.toJson())).toList());
}
