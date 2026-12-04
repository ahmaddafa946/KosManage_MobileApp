import 'owner_management.dart';

class WhatsAppConsent {
  const WhatsAppConsent({
    required this.tenantId,
    required this.propertyId,
    required this.phoneNumber,
    required this.consentStatus,
    this.id,
    this.consentSource,
    this.consentedAt,
    this.optedOutAt,
    this.optOutReason,
    this.notes,
  });

  final String? id;
  final String tenantId;
  final String propertyId;
  final String phoneNumber;
  final String consentStatus; // 'pending', 'opted_in', 'opted_out'
  final String? consentSource;
  final String? consentedAt;
  final String? optedOutAt;
  final String? optOutReason;
  final String? notes;

  bool get isOptedIn => consentStatus == 'opted_in';
  bool get isOptedOut => consentStatus == 'opted_out';

  factory WhatsAppConsent.fromJson(Map<String, dynamic> json) {
    return WhatsAppConsent(
      id: json['id'] as String?,
      tenantId: json['tenant_id'] as String? ?? '',
      propertyId: json['property_id'] as String? ?? '',
      phoneNumber: json['phone_number'] as String? ?? '',
      consentStatus: json['consent_status'] as String? ?? 'pending',
      consentSource: json['consent_source'] as String?,
      consentedAt: json['consented_at'] as String?,
      optedOutAt: json['opted_out_at'] as String?,
      optOutReason: json['opt_out_reason'] as String?,
      notes: json['notes'] as String?,
    );
  }
}

class BillingNotificationLog {
  const BillingNotificationLog({
    required this.id,
    required this.paymentId,
    required this.tenantId,
    required this.notificationType,
    required this.billingPeriod,
    required this.recipientPhone,
    required this.templateName,
    required this.messageBody,
    required this.status,
    required this.createdAt,
    this.wamid,
    this.errorCode,
    this.errorMessage,
    this.retryCount = 0,
    this.sentAt,
    this.deliveredAt,
    this.readAt,
    this.failedAt,
  });

  final String id;
  final String paymentId;
  final String tenantId;
  final String notificationType;
  final String billingPeriod;
  final String recipientPhone;
  final String templateName;
  final String messageBody;
  final String status; // 'queued', 'sent', 'delivered', 'read', 'failed'
  final String? wamid;
  final String? errorCode;
  final String? errorMessage;
  final int retryCount;
  final String? sentAt;
  final String? deliveredAt;
  final String? readAt;
  final String? failedAt;
  final String createdAt;

  factory BillingNotificationLog.fromJson(Map<String, dynamic> json) {
    return BillingNotificationLog(
      id: json['id'] as String? ?? '',
      paymentId: json['payment_id'] as String? ?? '',
      tenantId: json['tenant_id'] as String? ?? '',
      notificationType:
          json['notification_type'] as String? ?? 'initial_invoice',
      billingPeriod: json['billing_period'] as String? ?? '-',
      recipientPhone: json['recipient_phone'] as String? ?? '-',
      templateName:
          json['template_name'] as String? ?? 'kosmanage_billing_invoice',
      messageBody: json['message_body'] as String? ?? '',
      status: json['status'] as String? ?? 'queued',
      wamid: json['wamid'] as String?,
      errorCode: json['error_code'] as String?,
      errorMessage: json['error_message'] as String?,
      retryCount: (json['retry_count'] as num?)?.toInt() ?? 0,
      sentAt: json['sent_at'] as String?,
      deliveredAt: json['delivered_at'] as String?,
      readAt: json['read_at'] as String?,
      failedAt: json['failed_at'] as String?,
      createdAt: json['created_at'] as String? ?? '',
    );
  }
}

class WhatsAppConfigInfo {
  const WhatsAppConfigInfo({
    required this.mode,
    required this.isConfigured,
    required this.apiVersion,
    required this.businessPhoneDisplay,
    required this.phoneNumberIdConfigured,
    required this.accessTokenConfigured,
    required this.appSecretConfigured,
    required this.webhookVerifyTokenConfigured,
    required this.invoiceTemplateName,
    required this.reminderTemplateName,
    this.configurationError,
  });

  final String mode; // 'live_meta_cloud_api', 'mock_sandbox', 'unconfigured_error'
  final bool isConfigured;
  final String apiVersion;
  final String businessPhoneDisplay;
  final bool phoneNumberIdConfigured;
  final bool accessTokenConfigured;
  final bool appSecretConfigured;
  final bool webhookVerifyTokenConfigured;
  final String invoiceTemplateName;
  final String reminderTemplateName;
  final String? configurationError;

  bool get isLiveMode => mode == 'live_meta_cloud_api';
  bool get isMockMode => mode == 'mock_sandbox';
  bool get hasConfigurationError =>
      mode == 'unconfigured_error' ||
      (configurationError != null && configurationError!.trim().isNotEmpty);

  factory WhatsAppConfigInfo.fromJson(Map<String, dynamic> json) {
    return WhatsAppConfigInfo(
      mode: json['mode'] as String? ?? 'mock_sandbox',
      isConfigured: json['isConfigured'] as bool? ?? false,
      apiVersion: json['apiVersion'] as String? ?? 'v26.0',
      businessPhoneDisplay:
          json['businessPhoneDisplay'] as String? ?? 'Mode Simulasi Lokal',
      phoneNumberIdConfigured:
          json['phoneNumberIdConfigured'] as bool? ?? false,
      accessTokenConfigured: json['accessTokenConfigured'] as bool? ?? false,
      appSecretConfigured: json['appSecretConfigured'] as bool? ?? false,
      webhookVerifyTokenConfigured:
          json['webhookVerifyTokenConfigured'] as bool? ?? false,
      invoiceTemplateName:
          json['invoiceTemplateName'] as String? ?? 'kosmanage_billing_invoice',
      reminderTemplateName:
          json['reminderTemplateName'] as String? ??
          'kosmanage_payment_reminder',
      configurationError: json['configurationError'] as String?,
    );
  }
}

class WhatsAppBillingDashboardMetrics {
  const WhatsAppBillingDashboardMetrics({
    required this.totalBillsCount,
    required this.totalBilledAmount,
    required this.awaitingApprovalCount,
    required this.sentBillsCount,
    required this.unpaidBillsCount,
    required this.overdueBillsCount,
    required this.paidBillsCount,
    required this.totalPaidAmount,
    required this.totalOutstandingAmount,
  });

  final int totalBillsCount;
  final num totalBilledAmount;
  final int awaitingApprovalCount;
  final int sentBillsCount;
  final int unpaidBillsCount;
  final int overdueBillsCount;
  final int paidBillsCount;
  final num totalPaidAmount;
  final num totalOutstandingAmount;

  double get collectionRatio =>
      totalBilledAmount <= 0 ? 0 : (totalPaidAmount / totalBilledAmount).clamp(0.0, 1.0);
}

class WhatsAppBillingOverviewData {
  const WhatsAppBillingOverviewData({
    required this.property,
    required this.payments,
    required this.consentsByTenantId,
  });

  final OwnerProperty property;
  final List<OwnerPayment> payments;
  final Map<String, WhatsAppConsent> consentsByTenantId;
}
