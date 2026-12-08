import 'package:flutter_test/flutter_test.dart';

import 'package:kos_manage_mobile/domain/services/maintenance_telegram_notification.dart';

void main() {
  group('buildMaintenanceStatusTelegramPayload', () {
    test('targets the linked tenant and includes an idempotent event key', () {
      expect(
        buildMaintenanceStatusTelegramPayload(
          reportId: 'report-1',
          propertyId: 'property-1',
          tenantId: 'tenant-1',
          title: 'AC bocor',
          status: 'in_progress',
          updatedAt: '2026-12-08T10:00:00.000Z',
          roomNumber: 'A-01',
        ),
        {
          'event_type': 'tenant_maintenance_status_changed',
          'property_id': 'property-1',
          'tenant_id': 'tenant-1',
          'dedupe_key':
              'maintenance_status_changed:report-1:in_progress:2026-12-08T10:00:00.000Z',
          'data': {
            'title': 'AC bocor',
            'status': 'Sedang diproses',
            'room_number': 'A-01',
          },
        },
      );
    });

    test('uses a safe fallback when the room number is unavailable', () {
      final payload = buildMaintenanceStatusTelegramPayload(
        reportId: 'report-2',
        propertyId: 'property-1',
        tenantId: 'tenant-2',
        title: 'Lampu mati',
        status: 'resolved',
        updatedAt: '2026-12-08T11:00:00.000Z',
      );

      expect(payload['data'], {
        'title': 'Lampu mati',
        'status': 'Selesai',
        'room_number': '-',
      });
    });
  });
}
