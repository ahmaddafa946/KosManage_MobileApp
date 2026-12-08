import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/payment_transaction.dart';

abstract interface class PaymentTransactionRepository {
  Future<List<PaymentTransaction>> getMyTransactions(String tenantId);
  Future<PaymentTransaction?> getActiveTransaction(String paymentId);
}

class SupabasePaymentTransactionRepository implements PaymentTransactionRepository {
  SupabasePaymentTransactionRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<PaymentTransaction>> getMyTransactions(String tenantId) async {
    final rows = await _client
        .from('payment_transactions')
        .select('*')
        .eq('tenant_id', tenantId)
        .order('created_at', ascending: false)
        .limit(20);
    return (rows as List)
        .cast<Map<String, dynamic>>()
        .map(PaymentTransaction.fromJson)
        .toList(growable: false);
  }

  @override
  Future<PaymentTransaction?> getActiveTransaction(String paymentId) async {
    final row = await _client
        .from('payment_transactions')
        .select('*')
        .eq('payment_id', paymentId)
        .inFilter('status', ['created', 'pending', 'waiting_confirmation'])
        .limit(1)
        .maybeSingle();

    if (row == null) return null;
    return PaymentTransaction.fromJson(row);
  }
}
