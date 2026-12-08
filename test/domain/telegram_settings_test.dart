import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kos_manage_mobile/data/repositories/telegram_repository.dart';
import 'package:kos_manage_mobile/domain/models/app_role.dart';
import 'package:kos_manage_mobile/domain/models/telegram_settings.dart';
import 'package:kos_manage_mobile/domain/models/user_profile.dart';
import 'package:kos_manage_mobile/features/home/presentation/home_gate_page.dart';
import 'package:kos_manage_mobile/features/owner/application/owner_module_providers.dart';
import 'package:kos_manage_mobile/features/settings/presentation/telegram_notifications_page.dart';

class _FakeTelegramRepository implements TelegramRepository {
  TelegramConnectionInfo? connection;
  NotificationPreferences prefs = const NotificationPreferences();
  int createLinkCalls = 0;
  int unlinkCalls = 0;
  int testCalls = 0;

  @override
  Future<TelegramConnectionInfo?> getConnection() async => connection;

  @override
  Future<NotificationPreferences> getPreferences() async => prefs;

  @override
  Future<NotificationPreferences> savePreferences(
    String userId,
    NotificationPreferences preferences,
  ) async {
    prefs = preferences;
    return prefs;
  }

  @override
  Future<TelegramLinkInfo> createLink() async {
    createLinkCalls += 1;
    return const TelegramLinkInfo(
      deepLink: 'https://t.me/KosManageBot?start=token1234567890abcdef',
      expiresAt: '2026-12-07T15:10:00Z',
      expiresInSeconds: 600,
      botUsername: 'KosManageBot',
      botConfigured: true,
    );
  }

  @override
  Future<void> unlink() async {
    unlinkCalls += 1;
    connection = null;
  }

  @override
  Future<TelegramTestResult> sendTestNotification() async {
    testCalls += 1;
    return const TelegramTestResult(ok: true, mocked: true, messageId: 101);
  }
}

void main() {
  testWidgets(
    'TelegramNotificationsPage shows unlinked state and launches deep link',
    (tester) async {
      final repo = _FakeTelegramRepository();
      Uri? launchedUri;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            telegramRepositoryProvider.overrideWithValue(repo),
            currentProfileProvider.overrideWith(
              (ref) async => const UserProfile(
                id: 'owner-1',
                role: AppRole.owner,
                name: 'Owner Test',
              ),
            ),
          ],
          child: MaterialApp(
            home: TelegramNotificationsPage(
              launchDeepLink: (uri) async {
                launchedUri = uri;
                return true;
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Belum Terhubung'), findsOneWidget);
      expect(find.text('Hubungkan Telegram'), findsOneWidget);

      await tester.tap(find.text('Hubungkan Telegram'));
      await tester.pumpAndSettle();

      expect(repo.createLinkCalls, 1);
      expect(
        launchedUri.toString(),
        'https://t.me/KosManageBot?start=token1234567890abcdef',
      );
    },
  );

  testWidgets(
    'TelegramNotificationsPage shows linked state, sends test, and unlinks',
    (tester) async {
      final repo = _FakeTelegramRepository()
        ..connection = const TelegramConnectionInfo(
          id: 'conn-1',
          userId: 'owner-1',
          telegramChatId: '123456789',
          telegramUsername: 'owner_kos',
          isActive: true,
          isBlocked: false,
          linkedAt: '2026-12-07T10:00:00Z',
        );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            telegramRepositoryProvider.overrideWithValue(repo),
            currentProfileProvider.overrideWith(
              (ref) async => const UserProfile(
                id: 'owner-1',
                role: AppRole.owner,
                name: 'Owner Test',
              ),
            ),
          ],
          child: const MaterialApp(home: TelegramNotificationsPage()),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Terhubung'), findsOneWidget);
      expect(find.text('@owner_kos'), findsOneWidget);

      await tester.tap(find.text('Kirim Notifikasi Percobaan'));
      await tester.pumpAndSettle();
      expect(repo.testCalls, 1);

      await tester.tap(find.text('Putuskan Telegram'));
      await tester.pumpAndSettle();
      expect(repo.unlinkCalls, 1);
      expect(find.text('Belum Terhubung'), findsOneWidget);
    },
  );
}
