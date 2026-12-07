import 'package:flutter_test/flutter_test.dart';
import 'package:kos_manage_mobile/domain/models/owner_management.dart';

void main() {
  group('OwnerPayment & WhatsApp Billing Schema Compatibility', () {
    test('legacy payment rows default to not_required approval and not_sent delivery', () {
      final legacyJson = {
        'id': 'pay-legacy-1',
        'billing_period': '2026-10',
        'due_date': '2026-10-01',
        'amount_due': 1500000,
        'amount_paid': 1500000,
        'status': 'paid',
        'tenant': {'id': 'ten-1', 'name': 'Budi Santoso'},
        'room': {'id': 'room-1', 'room_number': '101'},
      };

      final payment = OwnerPayment.fromJson(legacyJson);

      expect(payment.id, 'pay-legacy-1');
      expect(payment.status, 'paid');
      expect(payment.billingApprovalStatus, 'not_required');
      expect(payment.whatsappDeliveryStatus, 'not_sent');
      expect(payment.remaining, 0);
    });

    test('WhatsApp Billing draft payment parses approval, delivery, and tenant phone fields', () {
      final draftJson = {
        'id': 'pay-wa-1',
        'invoice_number': 'INV/202611/TEN001',
        'billing_period': '2026-11',
        'due_date': '2026-11-05',
        'amount_due': 1750000,
        'amount_paid': 0,
        'status': 'unpaid',
        'billing_approval_status': 'draft',
        'whatsapp_delivery_status': 'not_sent',
        'created_at': '2026-11-01T08:00:00Z',
        'tenant': {
          'id': 'ten-1',
          'name': 'Siti Rahma',
          'phone': '081234567890',
        },
        'room': {'id': 'room-2', 'room_number': 'A-201'},
      };

      final payment = OwnerPayment.fromJson(draftJson);

      expect(payment.invoiceNumber, 'INV/202611/TEN001');
      expect(payment.billingApprovalStatus, 'draft');
      expect(payment.whatsappDeliveryStatus, 'not_sent');
      expect(payment.tenantName, 'Siti Rahma');
      expect(payment.tenantPhone, '081234567890');
      expect(payment.roomNumber, 'A-201');
      expect(payment.remaining, 1750000);
      expect(payment.createdAt, '2026-11-01T08:00:00Z');
    });
  });
}
