// Unit tests for the Family Group module (Use Cases 4.3.13 / 4.3.14 /
// 4.3.15): the user/household data model and the denormalised
// household-scoping invariant that lets a Homeowner and the Family
// Members they invite share one household's data.
//
// These are pure-Dart model tests with no Firebase dependency -- see
// safety_scoring_service_test.dart for why. The live invite / accept /
// view-access flow against Cloud Firestore and its security rules is
// exercised at the Integration and System testing levels instead.

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';

void main() {
  group('Household scoping invariant', () {
    test('a Homeowner owns a household whose id equals their own user id', () {
      // How registration seeds the account (AppState.register): every
      // account is a Homeowner of its own permanent household.
      final owner = HgUser(
        userId: 'uid-owner',
        name: 'Chang',
        email: 'owner@example.com',
        role: UserRole.homeowner,
        householdId: 'uid-owner',
      );
      expect(owner.role, UserRole.homeowner);
      expect(owner.householdId, owner.userId);
    });

    test('an invited Family Member points at the OWNER\'s household, not their own user id', () {
      final member = HgUser(
        userId: 'uid-member',
        name: 'Family',
        email: 'member@example.com',
        role: UserRole.familyMember,
        householdId: 'uid-owner', // the owning Homeowner's id
      );
      expect(member.role, UserRole.familyMember);
      expect(member.householdId, 'uid-owner');
      expect(member.householdId, isNot(member.userId));
    });

    test('every domain record carries the household id used to query it', () {
      // The denormalised householdId is what Firestore filters on
      // (where(\'householdId\', isEqualTo: ...)), so a shared household\'s
      // appliance and alert must both stamp the same id.
      const hid = 'uid-owner';
      final appliance = Appliance(
        applianceId: 'a1',
        householdId: hid,
        roomLabel: 'Kitchen',
        brand: 'X',
        model: 'Y',
        category: 'Fan',
        purchaseDate: DateTime(2024, 1, 1),
        estimatedLifespanYears: 8,
      );
      final alert = HgAlert(
        alertId: 'al1',
        householdId: hid,
        source: 'Sound Guardian',
        message: 'Smoke alarm heard',
        severity: HazardSeverity.critical,
        timestamp: DateTime(2026, 1, 1),
      );
      expect(appliance.householdId, hid);
      expect(alert.householdId, hid);
    });
  });

  group('Invitation lifecycle', () {
    test('a fresh invite is pending with no linked user id', () {
      final invite = FamilyGroupMember(
        memberId: 'm1',
        groupId: 'uid-owner',
        invitedName: 'Mum',
        invitedEmail: 'mum@example.com',
        isPending: true,
      );
      expect(invite.isPending, isTrue);
      expect(invite.userId, isNull);
    });

    test('accepting an invite links the user and clears the pending flag', () {
      final invite = FamilyGroupMember(
        memberId: 'm1',
        groupId: 'uid-owner',
        invitedName: 'Mum',
        invitedEmail: 'mum@example.com',
        isPending: true,
      );
      // Mirrors AppState.acceptInvite's mutation.
      invite
        ..userId = 'uid-member'
        ..isPending = false;
      expect(invite.userId, 'uid-member');
      expect(invite.isPending, isFalse);
    });
  });

  group('JSON round-trips', () {
    test('HgUser preserves role and household', () {
      final u = HgUser(
        userId: 'uid-member',
        name: 'Family',
        email: 'member@example.com',
        role: UserRole.familyMember,
        householdId: 'uid-owner',
        createdAt: DateTime(2026, 1, 1),
      );
      final back = HgUser.fromJson(u.toJson());
      expect(back.userId, 'uid-member');
      expect(back.role, UserRole.familyMember);
      expect(back.householdId, 'uid-owner');
    });

    test('FamilyGroup and FamilyGroupMember survive a round-trip', () {
      final g = FamilyGroup(groupId: 'uid-owner', ownerId: 'uid-owner');
      expect(FamilyGroup.fromJson(g.toJson()).ownerId, 'uid-owner');

      final m = FamilyGroupMember(
        memberId: 'm1',
        groupId: 'uid-owner',
        userId: 'uid-member',
        invitedName: 'Mum',
        invitedEmail: 'mum@example.com',
        isPending: false,
      );
      final back = FamilyGroupMember.fromJson(m.toJson());
      expect(back.memberId, 'm1');
      expect(back.groupId, 'uid-owner');
      expect(back.userId, 'uid-member');
      expect(back.isPending, isFalse);
    });

    test('a member invited by email has no user id until they accept', () {
      final pending = FamilyGroupMember.fromJson({
        'memberId': 'm2',
        'groupId': 'uid-owner',
        'userId': null,
        'invitedName': 'Dad',
        'invitedEmail': 'dad@example.com',
        'isPending': true,
      });
      expect(pending.userId, isNull);
      expect(pending.isPending, isTrue);
    });
  });
}
