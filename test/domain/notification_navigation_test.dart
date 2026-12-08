import 'package:flutter_test/flutter_test.dart';
import 'package:kos_manage_mobile/domain/services/notification_navigation.dart';

void main() {
  group('notificationDestination', () {
    test('routes maintenance events to maintenance reports', () {
      expect(notificationDestination('maintenance_created'), '/home?tab=reports');
      expect(notificationDestination('maintenance_status_changed'), '/home?tab=reports');
    });

    test('routes payment and billing events to payments', () {
      expect(notificationDestination('payment_success'), '/home?tab=payments');
      expect(notificationDestination('cash_confirmation_required'), '/home?tab=payments');
      expect(notificationDestination('invoice_created'), '/home?tab=payments');
    });

    test('unknown events return to dashboard', () {
      expect(notificationDestination('general_information'), '/home');
    });

    test('owner tab selection has a stable route for notification deep links', () {
      expect(ownerTabLocation(0), '/home');
      expect(ownerTabLocation(1), '/home?tab=rooms');
      expect(ownerTabLocation(2), '/home?tab=tenants');
      expect(ownerTabLocation(3), '/home?tab=payments');
      expect(ownerTabLocation(4), '/home?tab=reports');
    });
  });
}
