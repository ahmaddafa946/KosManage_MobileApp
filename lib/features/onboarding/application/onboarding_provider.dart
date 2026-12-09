import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kOnboardingCompletedKey = 'kosmanage_onboarding_completed';

/// Overridden in `main.dart` with the persisted SharedPreferences value.
/// Defaults to `true` so existing router/widget tests are not disrupted unless
/// explicitly testing first-install onboarding.
final initialOnboardingCompletedProvider = Provider<bool>((ref) => true);

class OnboardingController extends Notifier<bool> {
  @override
  bool build() {
    return ref.watch(initialOnboardingCompletedProvider);
  }

  Future<void> completeOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kOnboardingCompletedKey, true);
    state = true;
  }
}

final onboardingCompletedProvider =
    NotifierProvider<OnboardingController, bool>(OnboardingController.new);
