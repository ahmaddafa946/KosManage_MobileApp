import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../auth/application/auth_controller.dart';
import '../application/onboarding_provider.dart';

class _OnboardingSlideData {
  const _OnboardingSlideData({
    required this.title,
    required this.description,
    required this.primaryIcon,
    required this.secondaryIcons,
    required this.badgeLabel,
  });

  final String title;
  final String description;
  final IconData primaryIcon;
  final List<IconData> secondaryIcons;
  final String badgeLabel;
}

const List<_OnboardingSlideData> _slides = [
  _OnboardingSlideData(
    title: 'Selamat Datang di KosManage',
    description: 'Kelola seluruh aktivitas kos Anda dengan lebih praktis dan terorganisir dalam satu aplikasi.',
    primaryIcon: Icons.apartment_rounded,
    secondaryIcons: [Icons.home_work_outlined, Icons.verified_user_outlined],
    badgeLabel: 'Kelola Kos Lebih Mudah',
  ),
  _OnboardingSlideData(
    title: 'Pantau Kamar dan Penghuni',
    description: 'Kelola informasi kamar, data penghuni, status hunian, dan periode sewa dengan lebih mudah.',
    primaryIcon: Icons.meeting_room_rounded,
    secondaryIcons: [Icons.people_alt_outlined, Icons.fact_check_outlined],
    badgeLabel: 'Semua Data dalam Satu Tempat',
  ),
  _OnboardingSlideData(
    title: 'Kontrol Operasional Lebih Baik',
    description: 'Pantau pembayaran, laporan keuangan, serta keluhan pemeliharaan langsung dari aplikasi.',
    primaryIcon: Icons.analytics_rounded,
    secondaryIcons: [
      Icons.account_balance_wallet_outlined,
      Icons.build_circle_outlined,
    ],
    badgeLabel: 'Pembayaran dan Laporan',
  ),
];

class OnboardingPage extends ConsumerStatefulWidget {
  const OnboardingPage({super.key});

  @override
  ConsumerState<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends ConsumerState<OnboardingPage> {
  final PageController _pageController = PageController();
  int _currentPage = 0;
  bool _finishing = false;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _finishOnboarding() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    await ref.read(onboardingCompletedProvider.notifier).completeOnboarding();
    if (!mounted) return;
    final hasSession = ref.read(authRepositoryProvider).currentSession != null;
    context.go(hasSession ? '/home' : '/login');
  }

  void _nextSlide() {
    if (_currentPage < _slides.length - 1) {
      _pageController.animateToPage(
        _currentPage + 1,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    } else {
      _finishOnboarding();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isLastPage = _currentPage == _slides.length - 1;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Top bar with subtle skip button (native mobile onboarding pattern)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('onboarding-skip'),
                    onPressed: _finishing ? null : _finishOnboarding,
                    child: const Text('Lewati'),
                  ),
                ],
              ),
            ),

            // Slides
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _slides.length,
                onPageChanged: (index) => setState(() => _currentPage = index),
                itemBuilder: (context, index) {
                  final slide = _slides[index];
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      return SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 28),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: constraints.maxHeight,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              // Native vector-style illustration container
                              Container(
                                width: 176,
                                height: 176,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: scheme.primaryContainer.withValues(
                                    alpha: 0.65,
                                  ),
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Icon(
                                      slide.primaryIcon,
                                      size: 76,
                                      color: scheme.primary,
                                    ),
                                    Positioned(
                                      top: 22,
                                      right: 22,
                                      child: CircleAvatar(
                                        radius: 18,
                                        backgroundColor: scheme.surface,
                                        child: Icon(
                                          slide.secondaryIcons[0],
                                          size: 18,
                                          color: scheme.primary,
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      bottom: 22,
                                      left: 22,
                                      child: CircleAvatar(
                                        radius: 18,
                                        backgroundColor: scheme.surface,
                                        child: Icon(
                                          slide.secondaryIcons[1],
                                          size: 18,
                                          color: scheme.secondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 24),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.10),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  slide.badgeLabel,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                slide.title,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                slide.description,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  height: 1.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),

            // Bottom indicator dots + primary action button
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(_slides.length, (index) {
                      final active = index == _currentPage;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: active ? 24 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: active
                              ? scheme.primary
                              : scheme.outlineVariant,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton(
                      key: Key(
                        isLastPage ? 'onboarding-start' : 'onboarding-next',
                      ),
                      onPressed: _finishing ? null : _nextSlide,
                      child: Text(isLastPage ? 'Mulai' : 'Selanjutnya'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
