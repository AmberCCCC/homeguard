// Unit tests for the Appliance Passport module (Use Cases 4.3.5 / 4.3.6).
//
// The lifecycle maths and the maintenance-reminder model are pure Dart
// with no Firebase dependency, so they are unit-testable here -- see
// safety_scoring_service_test.dart for why these tests avoid Firebase.
// The live register/edit/sync against Cloud Firestore is exercised at the
// Integration and System testing levels instead.

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';

Appliance _appliance({
  required DateTime purchaseDate,
  int lifespanYears = 10,
}) =>
    Appliance(
      applianceId: 'a1',
      householdId: 'house-1',
      roomLabel: 'Kitchen',
      brand: 'Panasonic',
      model: 'NN-ST34',
      category: 'Microwave',
      purchaseDate: purchaseDate,
      estimatedLifespanYears: lifespanYears,
    );

void main() {
  group('Appliance.lifecycleRemainingFraction', () {
    test('a brand-new appliance reports (almost) a full life remaining', () {
      final a = _appliance(purchaseDate: DateTime.now());
      expect(a.lifecycleRemainingFraction, closeTo(1.0, 0.01));
    });

    test('an appliance halfway through its lifespan reports ~0.5', () {
      final a = _appliance(
        purchaseDate: DateTime.now().subtract(const Duration(days: 365 * 5)),
        lifespanYears: 10,
      );
      expect(a.lifecycleRemainingFraction, closeTo(0.5, 0.02));
    });

    test('an appliance past its lifespan is clamped to 0, never negative', () {
      final a = _appliance(
        purchaseDate: DateTime.now().subtract(const Duration(days: 365 * 12)),
        lifespanYears: 8,
      );
      expect(a.lifecycleRemainingFraction, 0.0);
    });

    test('a zero/invalid lifespan is treated as end-of-life, not a divide error', () {
      final a = _appliance(purchaseDate: DateTime.now(), lifespanYears: 0);
      expect(a.lifecycleRemainingFraction, 0.0);
    });
  });

  group('Appliance.riskLevel bands', () {
    test('maps remaining life to the documented Low/Medium/High bands', () {
      // > 0.5 -> Low, > 0.2 -> Medium, else High.
      expect(_appliance(purchaseDate: DateTime.now()).riskLevel, 'Low');
      expect(
          _appliance(
            purchaseDate:
                DateTime.now().subtract(const Duration(days: 365 * 7)),
            lifespanYears: 10,
          ).riskLevel,
          'Medium');
      expect(
          _appliance(
            purchaseDate:
                DateTime.now().subtract(const Duration(days: 365 * 9)),
            lifespanYears: 10,
          ).riskLevel,
          'High');
    });
  });

  group('Appliance.estimatedEndOfLife', () {
    test('is the purchase date plus the estimated lifespan', () {
      final bought = DateTime(2020, 1, 1);
      final a = _appliance(purchaseDate: bought, lifespanYears: 8);
      expect(a.estimatedEndOfLife, bought.add(const Duration(days: 8 * 365)));
    });
  });

  group('Reminder model', () {
    test('survives a JSON round-trip with its status and household intact', () {
      final r = Reminder(
        reminderId: 'r1',
        applianceId: 'a1',
        householdId: 'house-1',
        dueDate: DateTime(2026, 6, 1),
        status: ReminderStatus.done,
        notes: 'Serviced by technician',
      );
      final back = Reminder.fromJson(r.toJson());
      expect(back.reminderId, 'r1');
      expect(back.applianceId, 'a1');
      expect(back.householdId, 'house-1');
      expect(back.dueDate, DateTime(2026, 6, 1));
      expect(back.status, ReminderStatus.done);
      expect(back.notes, 'Serviced by technician');
    });

    test('an unknown stored status falls back to upcoming', () {
      final back = Reminder.fromJson({
        'reminderId': 'r1',
        'applianceId': 'a1',
        'householdId': 'house-1',
        'dueDate': DateTime(2026, 6, 1).toIso8601String(),
        'status': 'garbage-value',
      });
      expect(back.status, ReminderStatus.upcoming);
    });
  });

  group('Appliance carries the household scope', () {
    test('a registered appliance keeps its householdId through a round-trip', () {
      final a = _appliance(purchaseDate: DateTime(2023, 1, 1));
      final back = Appliance.fromJson(a.toJson());
      expect(back.householdId, 'house-1');
      expect(back.brand, 'Panasonic');
      expect(back.category, 'Microwave');
    });
  });
}
