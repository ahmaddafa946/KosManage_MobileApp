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
