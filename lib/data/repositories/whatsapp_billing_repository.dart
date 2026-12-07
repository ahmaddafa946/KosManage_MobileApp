import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/owner_management.dart';
import '../../domain/models/whatsapp_billing.dart';

abstract interface class WhatsAppBillingRepository {
  Future<List<OwnerPayment>> getBillingPayments(
    String propertyId, {
    String billingPeriod = '',
  });

  Future<Map<String, WhatsAppConsent>> getPropertyConsents(String propertyId);

  Future<WhatsAppConsent> getTenantConsent(String tenantId);

  Future<WhatsAppConsent> recordOptInConsent({
    required String tenantId,
    required String phoneNumber,
    required String consentSource,
    required String evidenceNotes,
  });

  Future<WhatsAppConsent> recordOptOutConsent({
    required String tenantId,
    required String optOutReason,
  });

  Future<int> generateDraftInvoices(
    String propertyId, {
    String? billingPeriod,
  });

  Future<void> approveBill(String paymentId);

  Future<void> cancelBill(String paymentId);

  Future<Map<String, dynamic>> sendBill(
    String paymentId, {
    bool isRetry = false,
  });

  Future<Map<String, dynamic>> sendDueReminders(String propertyId);

  Future<void> verifyManualPayment({
    required String paymentId,
    required String paymentMethod, // 'transfer' | 'cash'
  });

  Future<List<BillingNotificationLog>> getNotificationHistory(String paymentId);

  Future<WhatsAppConfigInfo> getWhatsAppConfigStatus();
}

class SupabaseWhatsAppBillingRepository implements WhatsAppBillingRepository {
  SupabaseWhatsAppBillingRepository(this._client);

  final SupabaseClient _client;

  Map<String, dynamic> _unwrapResponse(FunctionResponse response) {
    final data = response.data;
    if (data is Map<String, dynamic>) {
      if (data['error'] != null) {
        throw StateError(data['error'].toString());
      }
      return data;
    }
    if (data is Map) {
      final map = Map<String, dynamic>.from(data);
      if (map['error'] != null) {
        throw StateError(map['error'].toString());
      }
      return map;
    }
    return const <String, dynamic>{};
  }

  @override
  Future<List<OwnerPayment>> getBillingPayments(
    String propertyId, {
    String billingPeriod = '',
  }) async {
    var request = _client
        .from('payments')
        .select(
          '*, tenant:tenants!payments_tenant_id_fkey(id,name,phone), '
          'room:rooms!payments_room_id_fkey(id,room_number)',
        )
        .eq('property_id', propertyId);

    if (billingPeriod.trim().isNotEmpty) {
      request = request.eq('billing_period', billingPeriod.trim());
    }

    final rows = await request.order('due_date', ascending: false);
    return (rows as List)
        .cast<Map<String, dynamic>>()
        .map(OwnerPayment.fromJson)
        .toList(growable: false);
  }

  @override
  Future<Map<String, WhatsAppConsent>> getPropertyConsents(
    String propertyId,
  ) async {
    final rows = await _client
        .from('whatsapp_consents')
        .select('*')
        .eq('property_id', propertyId);

    final map = <String, WhatsAppConsent>{};
    for (final row in (rows as List).cast<Map<String, dynamic>>()) {
      final consent = WhatsAppConsent.fromJson(row);
      if (consent.tenantId.isNotEmpty) {
        map[consent.tenantId] = consent;
      }
    }
    return map;
  }

  @override
  Future<WhatsAppConsent> getTenantConsent(String tenantId) async {
    final response = await _client.functions.invoke(
      'consent',
      body: {
        'action': 'get_status',
        'tenant_id': tenantId,
      },
    );
    final payload = _unwrapResponse(response);
    final consentJson = payload['consent'];
    if (consentJson is Map) {
      return WhatsAppConsent.fromJson(Map<String, dynamic>.from(consentJson));
    }
    return WhatsAppConsent(
      tenantId: tenantId,
      propertyId: '',
      phoneNumber: '',
      consentStatus: 'pending',
    );
  }

  @override
  Future<WhatsAppConsent> recordOptInConsent({
    required String tenantId,
    required String phoneNumber,
    required String consentSource,
    required String evidenceNotes,
  }) async {
    final response = await _client.functions.invoke(
      'consent',
      body: {
        'action': 'opt_in',
        'tenant_id': tenantId,
        'phone_number': phoneNumber.trim(),
        'consent_source': consentSource,
        'notes': evidenceNotes.trim(),
      },
    );
    final payload = _unwrapResponse(response);
    final consentJson = payload['consent'];
    if (consentJson is Map) {
      return WhatsAppConsent.fromJson(Map<String, dynamic>.from(consentJson));
    }
    throw StateError('Respons persetujuan WhatsApp tidak valid.');
  }

  @override
  Future<WhatsAppConsent> recordOptOutConsent({
    required String tenantId,
    required String optOutReason,
  }) async {
    final response = await _client.functions.invoke(
      'consent',
      body: {
        'action': 'opt_out',
        'tenant_id': tenantId,
        'opt_out_reason': optOutReason.trim(),
      },
    );
    final payload = _unwrapResponse(response);
    final consentJson = payload['consent'];
    if (consentJson is Map) {
      return WhatsAppConsent.fromJson(Map<String, dynamic>.from(consentJson));
    }
    throw StateError('Respons opt-out WhatsApp tidak valid.');
  }

  @override
  Future<int> generateDraftInvoices(
    String propertyId, {
    String? billingPeriod,
  }) async {
    final response = await _client.functions.invoke(
      'whatsapp-billing',
      body: {
        'action': 'generate_drafts',
        'property_id': propertyId,
        if (billingPeriod != null && billingPeriod.trim().isNotEmpty)
          'billing_period': billingPeriod.trim(),
      },
    );
    final payload = _unwrapResponse(response);
    return (payload['generated_count'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<void> approveBill(String paymentId) async {
    final response = await _client.functions.invoke(
      'whatsapp-billing',
      body: {
        'action': 'approve_bill',
        'payment_id': paymentId,
      },
    );
    _unwrapResponse(response);
  }

  @override
  Future<void> cancelBill(String paymentId) async {
    final response = await _client.functions.invoke(
      'whatsapp-billing',
      body: {
        'action': 'cancel_bill',
        'payment_id': paymentId,
      },
    );
    _unwrapResponse(response);
  }

  @override
  Future<Map<String, dynamic>> sendBill(
    String paymentId, {
    bool isRetry = false,
  }) async {
    final response = await _client.functions.invoke(
      'whatsapp-billing',
      body: {
        'action': isRetry ? 'retry_bill' : 'send_bill',
        'payment_id': paymentId,
      },
    );
    return _unwrapResponse(response);
  }

  @override
  Future<Map<String, dynamic>> sendDueReminders(String propertyId) async {
    final response = await _client.functions.invoke(
      'whatsapp-billing',
      body: {
        'action': 'send_reminders',
        'property_id': propertyId,
      },
    );
    return _unwrapResponse(response);
  }

  @override
  Future<void> verifyManualPayment({
    required String paymentId,
    required String paymentMethod,
  }) async {
    final response = await _client.functions.invoke(
      'whatsapp-billing',
      body: {
        'action': 'verify_manual_payment',
        'payment_id': paymentId,
        'payment_method': paymentMethod,
      },
    );
    _unwrapResponse(response);
  }

  @override
  Future<List<BillingNotificationLog>> getNotificationHistory(
    String paymentId,
  ) async {
    final rows = await _client
        .from('billing_notifications')
        .select('*')
        .eq('payment_id', paymentId)
        .order('created_at', ascending: false);

    return (rows as List)
        .cast<Map<String, dynamic>>()
        .map(BillingNotificationLog.fromJson)
        .toList(growable: false);
  }

  @override
  Future<WhatsAppConfigInfo> getWhatsAppConfigStatus() async {
    final response = await _client.functions.invoke(
      'whatsapp-billing',
      body: const {'action': 'config_status'},
    );
    final payload = _unwrapResponse(response);
    final configJson = payload['config'];
    if (configJson is Map) {
      return WhatsAppConfigInfo.fromJson(
        Map<String, dynamic>.from(configJson),
      );
    }
    throw StateError('Gagal memuat status konfigurasi WhatsApp Business.');
  }
}
