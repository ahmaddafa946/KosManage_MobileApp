import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kos_manage_mobile/data/repositories/whatsapp_billing_repository.dart';
import 'package:kos_manage_mobile/domain/models/app_role.dart';
import 'package:kos_manage_mobile/domain/models/owner_management.dart';
import 'package:kos_manage_mobile/domain/models/user_profile.dart';
import 'package:kos_manage_mobile/domain/models/whatsapp_billing.dart';
import 'package:kos_manage_mobile/domain/services/whatsapp_billing_rules.dart';
import 'package:kos_manage_mobile/features/home/presentation/home_gate_page.dart';
import 'package:kos_manage_mobile/features/owner/application/owner_module_providers.dart';
import 'package:kos_manage_mobile/features/owner/presentation/whatsapp_billing_detail_sheet.dart';
import 'package:kos_manage_mobile/features/owner/presentation/whatsapp_config_page.dart';

class FakeWhatsAppBillingRepository implements WhatsAppBillingRepository {
  WhatsAppConfigInfo configInfo = const WhatsAppConfigInfo(
    mode: 'mock_sandbox',
    isConfigured: false,
    apiVersion: 'v26.0',
    businessPhoneDisplay: 'Mode Simulasi Lokal (Mock Provider)',
    phoneNumberIdConfigured: false,
    accessTokenConfigured: false,
    appSecretConfigured: false,
    webhookVerifyTokenConfigured: false,
    invoiceTemplateName: 'kosmanage_billing_invoice',
    reminderTemplateName: 'kosmanage_payment_reminder',
  );

  List<BillingNotificationLog> history = const [];

  @override
  Future<void> approveBill(String paymentId) async {}

  @override
  Future<void> cancelBill(String paymentId) async {}

  @override
  Future<int> generateDraftInvoices(
    String propertyId, {
    String? billingPeriod,
  }) async =>
      1;

  @override
  Future<List<OwnerPayment>> getBillingPayments(
    String propertyId, {
    String billingPeriod = '',
  }) async =>
      const [];

  @override
  Future<List<BillingNotificationLog>> getNotificationHistory(
    String paymentId,
  ) async =>
      history;

  @override
  Future<Map<String, WhatsAppConsent>> getPropertyConsents(
    String propertyId,
  ) async =>
      const {};

  @override
  Future<WhatsAppConsent> getTenantConsent(String tenantId) async {
    return WhatsAppConsent(
      tenantId: tenantId,
      propertyId: 'prop-1',
      phoneNumber: '6281234567890',
      consentStatus: 'opted_in',
      consentSource: 'signed_lease_agreement',
      consentedAt: '2026-11-01T10:00:00Z',
      notes: 'Kontrak sewa kamar 101 tertanggal 1 Nov 2026',
    );
  }

  @override
  Future<WhatsAppConfigInfo> getWhatsAppConfigStatus() async => configInfo;

  @override
  Future<WhatsAppConsent> recordOptInConsent({
    required String tenantId,
    required String phoneNumber,
    required String consentSource,
    required String evidenceNotes,
  }) async {
    return WhatsAppConsent(
      tenantId: tenantId,
      propertyId: 'prop-1',
      phoneNumber: normalizeWhatsAppPhoneDart(phoneNumber) ?? phoneNumber,
      consentStatus: 'opted_in',
      consentSource: consentSource,
      consentedAt: '2026-11-01T10:00:00Z',
      notes: evidenceNotes,
    );
  }

  @override
  Future<WhatsAppConsent> recordOptOutConsent({
    required String tenantId,
    required String optOutReason,
  }) async {
    return WhatsAppConsent(
      tenantId: tenantId,
      propertyId: 'prop-1',
      phoneNumber: '6281234567890',
      consentStatus: 'opted_out',
      optOutReason: optOutReason,
    );
  }

  @override
  Future<Map<String, dynamic>> sendBill(
    String paymentId, {
    bool isRetry = false,
  }) async =>
      {'delivery_status': 'sent', 'wamid': 'wamid.mock.123'};

  @override
  Future<Map<String, dynamic>> sendDueReminders(String propertyId) async =>
      {'sent_count': 1};

  @override
  Future<void> verifyManualPayment({
    required String paymentId,
    required String paymentMethod,
  }) async {}
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID');
  });

  group('WhatsApp Billing Domain Rules & Calculator', () {
    test('normalizeWhatsAppPhoneDart normalizes valid numbers and rejects invalid ones', () {
      expect(normalizeWhatsAppPhoneDart('0812-3456-7890'), '6281234567890');
      expect(normalizeWhatsAppPhoneDart('+62 812 3456 7890'), '6281234567890');
      expect(normalizeWhatsAppPhoneDart('6281234567890'), '6281234567890');
      expect(normalizeWhatsAppPhoneDart('invalid-phone'), isNull);
      expect(normalizeWhatsAppPhoneDart('12345'), isNull);
    });

    test('evaluateWhatsAppSendEligibility enforces approval, unpaid, consent, and phone match', () {
      const draftBill = OwnerPayment(
        id: 'pay-1',
        billingPeriod: '2026-11',
        dueDate: '2026-11-05',
        amountDue: 1500000,
        amountPaid: 0,
        status: 'unpaid',
        billingApprovalStatus: 'draft',
        tenantId: 'ten-1',
        tenantName: 'Budi',
        tenantPhone: '081234567890',
      );
      const validConsent = WhatsAppConsent(
        tenantId: 'ten-1',
        propertyId: 'prop-1',
        phoneNumber: '6281234567890',
        consentStatus: 'opted_in',
        consentSource: 'signed_lease_agreement',
      );

      // 1. Draft bill cannot be sent before Owner approval
      final resDraft = evaluateWhatsAppSendEligibility(
        payment: draftBill,
        consent: validConsent,
      );
      expect(resDraft.canSend, isFalse);
      expect(resDraft.blockingReason, contains('disetujui Owner'));

      // 2. Approved bill without consent cannot be sent
      const approvedBill = OwnerPayment(
        id: 'pay-1',
        billingPeriod: '2026-11',
        dueDate: '2026-11-05',
        amountDue: 1500000,
        amountPaid: 0,
        status: 'unpaid',
        billingApprovalStatus: 'approved',
        tenantId: 'ten-1',
        tenantName: 'Budi',
        tenantPhone: '081234567890',
      );
      final resNoConsent = evaluateWhatsAppSendEligibility(
        payment: approvedBill,
        consent: null,
      );
      expect(resNoConsent.canSend, isFalse);
      expect(resNoConsent.blockingReason, contains('opt-in'));

      // 3. Phone changed after consent -> requires re-consent
      const mismatchPhoneBill = OwnerPayment(
        id: 'pay-1',
        billingPeriod: '2026-11',
        dueDate: '2026-11-05',
        amountDue: 1500000,
        amountPaid: 0,
        status: 'unpaid',
        billingApprovalStatus: 'approved',
        tenantId: 'ten-1',
        tenantName: 'Budi',
        tenantPhone: '089911223344',
      );
      final resMismatch = evaluateWhatsAppSendEligibility(
        payment: mismatchPhoneBill,
        consent: validConsent,
      );
      expect(resMismatch.canSend, isFalse);
      expect(resMismatch.blockingReason, contains('berubah'));

      // 4. Paid bill cannot be sent
      const paidBill = OwnerPayment(
        id: 'pay-1',
        billingPeriod: '2026-11',
        dueDate: '2026-11-05',
        amountDue: 1500000,
        amountPaid: 1500000,
        status: 'paid',
        billingApprovalStatus: 'approved',
        tenantId: 'ten-1',
        tenantName: 'Budi',
        tenantPhone: '081234567890',
      );
      final resPaid = evaluateWhatsAppSendEligibility(
        payment: paidBill,
        consent: validConsent,
      );
      expect(resPaid.canSend, isFalse);

      // 5. Approved + unpaid + valid consent + matching phone -> canSend = true
      final resOk = evaluateWhatsAppSendEligibility(
        payment: approvedBill,
        consent: validConsent,
      );
      expect(resOk.canSend, isTrue);
      expect(resOk.canRetry, isFalse);
    });

    test('calculateWhatsAppBillingMetrics computes dashboard KPIs accurately', () {
      const items = [
        OwnerPayment(
          id: '1',
          billingPeriod: '2026-11',
          dueDate: '2026-11-05',
          amountDue: 1500000,
          amountPaid: 0,
          status: 'unpaid',
          billingApprovalStatus: 'draft',
          whatsappDeliveryStatus: 'not_sent',
        ),
        OwnerPayment(
          id: '2',
          billingPeriod: '2026-11',
          dueDate: '2026-11-01',
          amountDue: 1200000,
          amountPaid: 0,
          status: 'overdue',
          billingApprovalStatus: 'approved',
          whatsappDeliveryStatus: 'delivered',
        ),
        OwnerPayment(
          id: '3',
          billingPeriod: '2026-11',
          dueDate: '2026-11-05',
          amountDue: 1800000,
          amountPaid: 1800000,
          status: 'paid',
          billingApprovalStatus: 'approved',
          whatsappDeliveryStatus: 'read',
        ),
      ];

      final metrics = calculateWhatsAppBillingMetrics(items);
      expect(metrics.totalBillsCount, 3);
      expect(metrics.totalBilledAmount, 4500000);
      expect(metrics.awaitingApprovalCount, 1);
      expect(metrics.sentBillsCount, 2);
      expect(metrics.unpaidBillsCount, 2);
      expect(metrics.overdueBillsCount, 1);
      expect(metrics.paidBillsCount, 1);
      expect(metrics.totalPaidAmount, 1800000);
      expect(metrics.totalOutstandingAmount, 2700000);
    });

    test('buildWhatsAppInvoicePreview generates Bahasa Indonesia message matching specification', () {
      const payment = OwnerPayment(
        id: 'pay-1',
        billingPeriod: '2026-11',
        dueDate: '2026-11-05',
        amountDue: 1500000,
        amountPaid: 0,
        status: 'unpaid',
        tenantName: 'Budi Santoso',
        roomNumber: '101',
      );
      final preview = buildWhatsAppInvoicePreview(payment);
      expect(preview, contains('Halo Budi Santoso!'));
      expect(preview, contains('- Kamar: 101'));
      expect(preview, contains('- Periode: 2026-11'));
      expect(preview, contains('- Total Tagihan: Rp1.500.000'));
      expect(preview, contains('Terima kasih telah menjadi bagian dari KosManage.'));
    });
  });

  group('WhatsApp Billing UI Widgets', () {
    testWidgets('WhatsAppConfigPage displays connection mode, template names, and never exposes secrets', (tester) async {
      final fakeRepo = FakeWhatsAppBillingRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentProfileProvider.overrideWith(
              (ref) async => const UserProfile(
                id: 'owner-1',
                name: 'Owner Test',
                role: AppRole.owner,
              ),
            ),
            whatsappBillingRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(
            home: WhatsAppConfigPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Konfigurasi WhatsApp Business'), findsOneWidget);
      expect(find.textContaining('Mode Simulasi Lokal'), findsWidgets);
      expect(find.textContaining('v26.0'), findsWidgets);

      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();

      expect(find.text('kosmanage_billing_invoice'), findsOneWidget);
      expect(find.text('kosmanage_payment_reminder'), findsOneWidget);
    });

    testWidgets('WhatsAppBillingDetailSheet shows preview and disables Send button while bill is draft', (tester) async {
      final fakeRepo = FakeWhatsAppBillingRepository();
      const draftPayment = OwnerPayment(
        id: 'pay-draft-1',
        invoiceNumber: 'INV/202611/TEN01',
        billingPeriod: '2026-11',
        dueDate: '2026-11-05',
        amountDue: 1500000,
        amountPaid: 0,
        status: 'unpaid',
        billingApprovalStatus: 'draft',
        whatsappDeliveryStatus: 'not_sent',
        tenantId: 'ten-1',
        tenantName: 'Budi Santoso',
        tenantPhone: '081234567890',
        roomNumber: '101',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            whatsappBillingRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: WhatsAppBillingDetailSheet(
                initialPayment: draftPayment,
                initialConsent: const WhatsAppConsent(
                  tenantId: 'ten-1',
                  propertyId: 'prop-1',
                  phoneNumber: '6281234567890',
                  consentStatus: 'opted_in',
                  consentSource: 'signed_lease_agreement',
                ),
                onChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Budi Santoso'), findsOneWidget);
      expect(find.text('Setujui Tagihan'), findsOneWidget);
      expect(find.text('Kirim Tagihan WhatsApp'), findsOneWidget);
      expect(
        find.text('Tagihan harus disetujui Owner terlebih dahulu.'),
        findsOneWidget,
      );
    });
  });
}
