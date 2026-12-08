String notificationDestination(String type) {
  if (type.startsWith('maintenance_')) return '/home?tab=reports';
  if (type.startsWith('payment_') ||
      type.startsWith('tenant_payment_') ||
      type.startsWith('cash_') ||
      type.contains('invoice') ||
      type.contains('billing')) {
    return '/home?tab=payments';
  }
  return '/home';
}

/// Returns the canonical route for an Owner bottom-navigation destination.
/// Keeping the route in sync with the selected tab lets repeated notification
/// deep links select the same destination reliably.
String ownerTabLocation(int index) => switch (index) {
      1 => '/home?tab=rooms',
      2 => '/home?tab=tenants',
      3 => '/home?tab=payments',
      4 => '/home?tab=reports',
      _ => '/home',
    };
