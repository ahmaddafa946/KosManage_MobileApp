import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/telegram_settings.dart';

abstract class TelegramRepository {
  Future<TelegramConnectionInfo?> getConnection();
  Future<NotificationPreferences> getPreferences();
  Future<NotificationPreferences> savePreferences(
    String userId,
    NotificationPreferences preferences,
  );
  Future<TelegramLinkInfo> createLink();
  Future<void> unlink();
  Future<TelegramTestResult> sendTestNotification();
}

class SupabaseTelegramRepository implements TelegramRepository {
  SupabaseTelegramRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<TelegramConnectionInfo?> getConnection() async {
    final row = await _client
        .from('user_telegram_connections')
        .select(
          'id, user_id, telegram_chat_id, telegram_username, telegram_first_name, is_active, is_blocked, linked_at',
        )
        .maybeSingle();
    if (row == null) return null;
    return TelegramConnectionInfo.fromJson(Map<String, dynamic>.from(row));
  }

  @override
  Future<NotificationPreferences> getPreferences() async {
    final row = await _client
        .from('user_notification_preferences')
        .select(
          'telegram_enabled, notify_payments, notify_billing, notify_maintenance, notify_lease, notify_finance_summary',
        )
        .maybeSingle();
    if (row == null) return const NotificationPreferences();
    return NotificationPreferences.fromJson(Map<String, dynamic>.from(row));
  }

  @override
  Future<NotificationPreferences> savePreferences(
    String userId,
    NotificationPreferences preferences,
  ) async {
    final row = await _client
        .from('user_notification_preferences')
        .upsert(preferences.toUpsertJson(userId), onConflict: 'user_id')
        .select(
          'telegram_enabled, notify_payments, notify_billing, notify_maintenance, notify_lease, notify_finance_summary',
        )
        .single();
    return NotificationPreferences.fromJson(Map<String, dynamic>.from(row));
  }

  @override
  Future<TelegramLinkInfo> createLink() async {
    final res = await _client.functions.invoke('telegram-link', body: const {});
    final data = _asMap(res.data);
    if (res.status >= 400 || data['error'] != null) {
      throw StateError(
        (data['error'] as String?) ?? 'Gagal membuat tautan Telegram.',
      );
    }
    return TelegramLinkInfo.fromJson(data);
  }

  @override
  Future<void> unlink() async {
    final res = await _client.functions.invoke('telegram-unlink', body: const {});
    final data = _asMap(res.data);
    if (res.status >= 400 || data['error'] != null) {
      throw StateError(
        (data['error'] as String?) ?? 'Gagal memutuskan koneksi Telegram.',
      );
    }
  }

  @override
  Future<TelegramTestResult> sendTestNotification() async {
    final res = await _client.functions.invoke('telegram-test', body: const {});
    final data = _asMap(res.data);
    if (res.status >= 400 || data['error'] != null) {
      throw StateError(
        (data['error'] as String?) ?? 'Gagal mengirim notifikasi percobaan.',
      );
    }
    return TelegramTestResult(
      ok: data['ok'] as bool? ?? true,
      mocked: data['mocked'] as bool? ?? false,
      messageId: (data['message_id'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> _asMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{};
  }
}
