// The Dashboard shows one banner for every waiting Family Group
// invitation, naming the earliest inviter first.

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/screens/dashboard/safety_dashboard_screen.dart';

void main() {
  test('one, two or more inviters read naturally', () {
    expect(invitationHeadline(['Amber']), 'Amber invited you to their household');
    expect(invitationHeadline(['Amber', 'Yuan You']),
        'Amber and Yuan You invited you to their households');
    expect(invitationHeadline(['Amber', 'Yuan You', 'ZW']),
        'Amber and 2 others invited you to their households');
    expect(invitationHeadline(['Amber', 'B', 'C', 'D']),
        'Amber and 3 others invited you to their households');
    expect(invitationHeadline([]), '');
  });
}
