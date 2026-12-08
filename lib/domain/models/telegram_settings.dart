class TelegramConnectionInfo {
  const TelegramConnectionInfo({
    required this.id,
    required this.userId,
    required this.telegramChatId,
    required this.isActive,
    required this.isBlocked,
    required this.linkedAt,
    this.telegramUsername,
    this.telegramFirstName,
  });

  final String id;
  final String userId;
  final String telegramChatId;
  final String? telegramUsername;
  final String? telegramFirstName;
  final bool isActive;
  final bool isBlocked;
  final String linkedAt;

  String get displayLabel {
    if (telegramUsername != null && telegramUsername!.trim().isNotEmpty) {
      return '@${telegramUsername!.trim()}';
    }
    if (telegramFirstName != null && telegramFirstName!.trim().isNotEmpty) {
      return telegramFirstName!.trim();
    }
    return 'Akun Telegram Terhubung';
  }

  factory TelegramConnectionInfo.fromJson(Map<String, dynamic> json) {
    return TelegramConnectionInfo(
      id: json['id'] as String? ?? '',
      userId: json['user_id'] as String? ?? '',
      telegramChatId: json['telegram_chat_id'] as String? ?? '',
      telegramUsername: json['telegram_username'] as String?,
      telegramFirstName: json['telegram_first_name'] as String?,
      isActive: json['is_active'] as bool? ?? true,
      isBlocked: json['is_blocked'] as bool? ?? false,
      linkedAt: json['linked_at'] as String? ?? '',
    );
  }
}

class NotificationPreferences {
  const NotificationPreferences({
    this.telegramEnabled = true,
    this.notifyPayments = true,
    this.notifyBilling = true,
    this.notifyMaintenance = true,
    this.notifyLease = true,
    this.notifyFinanceSummary = true,
  });

  final bool telegramEnabled;
  final bool notifyPayments;
  final bool notifyBilling;
  final bool notifyMaintenance;
  final bool notifyLease;
  final bool notifyFinanceSummary;

  NotificationPreferences copyWith({
    bool? telegramEnabled,
    bool? notifyPayments,
    bool? notifyBilling,
    bool? notifyMaintenance,
    bool? notifyLease,
    bool? notifyFinanceSummary,
  }) {
    return NotificationPreferences(
      telegramEnabled: telegramEnabled ?? this.telegramEnabled,
      notifyPayments: notifyPayments ?? this.notifyPayments,
      notifyBilling: notifyBilling ?? this.notifyBilling,
      notifyMaintenance: notifyMaintenance ?? this.notifyMaintenance,
      notifyLease: notifyLease ?? this.notifyLease,
      notifyFinanceSummary: notifyFinanceSummary ?? this.notifyFinanceSummary,
    );
  }

  factory NotificationPreferences.fromJson(Map<String, dynamic> json) {
    return NotificationPreferences(
      telegramEnabled: json['telegram_enabled'] as bool? ?? true,
      notifyPayments: json['notify_payments'] as bool? ?? true,
      notifyBilling: json['notify_billing'] as bool? ?? true,
      notifyMaintenance: json['notify_maintenance'] as bool? ?? true,
      notifyLease: json['notify_lease'] as bool? ?? true,
      notifyFinanceSummary: json['notify_finance_summary'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toUpsertJson(String userId) {
    return {
      'user_id': userId,
      'telegram_enabled': telegramEnabled,
      'notify_payments': notifyPayments,
      'notify_billing': notifyBilling,
      'notify_maintenance': notifyMaintenance,
      'notify_lease': notifyLease,
      'notify_finance_summary': notifyFinanceSummary,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
  }
}

class TelegramLinkInfo {
  const TelegramLinkInfo({
    required this.expiresAt,
    required this.expiresInSeconds,
    required this.botConfigured,
    this.deepLink,
    this.botUsername,
  });

  final String? deepLink;
  final String expiresAt;
  final int expiresInSeconds;
  final String? botUsername;
  final bool botConfigured;

  factory TelegramLinkInfo.fromJson(Map<String, dynamic> json) {
    return TelegramLinkInfo(
      deepLink: json['deep_link'] as String?,
      expiresAt: json['expires_at'] as String? ?? '',
      expiresInSeconds: (json['expires_in_seconds'] as num?)?.toInt() ?? 600,
      botUsername: json['bot_username'] as String?,
      botConfigured: json['bot_configured'] as bool? ?? false,
    );
  }
}

class TelegramTestResult {
  const TelegramTestResult({
    required this.ok,
    this.mocked = false,
    this.messageId,
  });

  final bool ok;
  final bool mocked;
  final int? messageId;
}
