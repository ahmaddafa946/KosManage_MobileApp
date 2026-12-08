import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../domain/models/user_profile.dart';
import '../../shared/presentation/notification_bell_button.dart';
import '../../../domain/services/notification_navigation.dart';
import 'owner_dashboard_page.dart';
import 'payments_page.dart';
import 'reports_page.dart';
import 'rooms_page.dart';
import 'tenants_page.dart';

class OwnerShellPage extends StatefulWidget {
  const OwnerShellPage({
    super.key,
    required this.profile,
    this.initialTab = 0,
  });

  final UserProfile profile;
  final int initialTab;

  @override
  State<OwnerShellPage> createState() => _OwnerShellPageState();
}

class _OwnerShellPageState extends State<OwnerShellPage> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _index = widget.initialTab.clamp(0, 4).toInt();
  }

  static const _items = [
    (
      label: 'Dashboard',
      icon: Icons.dashboard_outlined,
      selectedIcon: Icons.dashboard_rounded,
      title: 'Dashboard Kos',
    ),
    (
      label: 'Kamar',
      icon: Icons.meeting_room_outlined,
      selectedIcon: Icons.meeting_room_rounded,
      title: 'Daftar Kamar',
    ),
    (
      label: 'Penghuni',
      icon: Icons.people_outline,
      selectedIcon: Icons.people_rounded,
      title: 'Kelola Penghuni',
    ),
    (
      label: 'Pembayaran',
      icon: Icons.payments_outlined,
      selectedIcon: Icons.payments_rounded,
      title: 'Catatan Pembayaran',
    ),
    (
      label: 'Laporan',
      icon: Icons.assessment_outlined,
      selectedIcon: Icons.assessment_rounded,
      title: 'Laporan & Keuangan',
    ),
  ];

  void _onNavigate(int index) {
    if (index < 0 || index >= _items.length) return;

    // Keep the route query synchronized with the selected bottom tab so a
    // later notification deep link can select the same tab again.
    final destination = ownerTabLocation(index);
    if (GoRouterState.of(context).uri.toString() != destination) {
      context.go(destination);
    }
    if (_index != index) setState(() => _index = index);
  }

  @override
  void didUpdateWidget(covariant OwnerShellPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.id != widget.profile.id) {
      _index = 0;
    } else if (oldWidget.initialTab != widget.initialTab) {
      _index = widget.initialTab.clamp(0, 4).toInt();
    }
  }

  Widget _buildPage() {
    final ownerKey = widget.profile.id;
    switch (_index) {
      case 1:
        return RoomsPage(key: ValueKey('rooms-$ownerKey'));
      case 2:
        return TenantsPage(key: ValueKey('tenants-$ownerKey'));
      case 3:
        return PaymentsPage(key: ValueKey('payments-$ownerKey'));
      case 4:
        return ReportsPage(key: ValueKey('reports-$ownerKey'));
      default:
        return OwnerDashboardPage(
          key: ValueKey('dashboard-$ownerKey'),
          onNavigateTab: _onNavigate,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = _items[_index];
    final colorScheme = Theme.of(context).colorScheme;
    final initial = widget.profile.name.isNotEmpty
        ? widget.profile.name.substring(0, 1).toUpperCase()
        : 'P';

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              item.title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            Text(
              'KosManage Mobile',
              style: TextStyle(
                fontSize: 11,
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        actions: [
          const NotificationBellButton(),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => context.push('/settings'),
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: colorScheme.primary.withValues(alpha: 0.5),
                    width: 1.5,
                  ),
                ),
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: colorScheme.primaryContainer,
                  child: Text(
                    initial,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: _buildPage(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _onNavigate,
        destinations: _items
            .map(
              (item) => NavigationDestination(
                icon: Icon(item.icon),
                selectedIcon: Icon(item.selectedIcon),
                label: item.label,
              ),
            )
            .toList(),
      ),
    );
  }
}
