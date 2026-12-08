/// Builds the authenticated Edge Function payload for a maintenance
/// status update. Kept pure so the event contract can be unit-tested.
Map<String, dynamic> buildMaintenanceStatusTelegramPayload({
  required String reportId,
  required String propertyId,
  required String tenantId,
  required String title,
  required String status,
  required String updatedAt,
  String? roomNumber,
}) {
  final statusLabel = switch (status) {
    'submitted' => 'Diajukan',
    'in_progress' => 'Sedang diproses',
    'resolved' => 'Selesai',
    'closed' => 'Ditutup',
    _ => status,
  };

  return {
    'event_type': 'tenant_maintenance_status_changed',
    'property_id': propertyId,
    'tenant_id': tenantId,
    'dedupe_key': 'maintenance_status_changed:$reportId:$status:$updatedAt',
    'data': {
      'title': title,
      'status': statusLabel,
      'room_number': roomNumber?.trim().isNotEmpty == true
          ? roomNumber!.trim()
          : '-',
    },
  };
}
