import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_config.dart';

final loanOsRepositoryProvider = Provider<LoanOsRepository>((ref) {
  return LoanOsRepository(ref.watch(supabaseClientProvider));
});

class LoanOsRepository {
  LoanOsRepository(this._client);

  final SupabaseClient _client;

  Future<List<Map<String, dynamic>>> fetchCustomers() async {
    final rows = await _client
        .from('customers')
        .select('id, name, phone, whatsapp_phone, address, notes, revision, updated_at')
        .isFilter('archived_at', null)
        .order('name');
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<List<Map<String, dynamic>>> fetchLoans() async {
    final rows = await _client
        .from('loans')
        .select('id, customer_id, loan_number, original_principal_paise, status, loan_date, rate_percent, rate_period')
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<List<Map<String, dynamic>>> fetchTransactions() async {
    final rows = await _client
        .from('transactions')
        .select('id, loan_id, event_type, amount_paise, effective_date, payment_mode, event_seq')
        .order('event_seq', ascending: false)
        .limit(25);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<Map<String, dynamic>> createCustomer({
    required String name,
    String? phone,
    String? whatsappPhone,
    String? address,
    String? notes,
  }) async {
    final result = await _client.rpc(
      'create_customer',
      params: {
        'p_name': name,
        'p_phone': phone,
        'p_whatsapp_phone': whatsappPhone,
        'p_address': address,
        'p_notes': notes,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  Future<Map<String, dynamic>> updateCustomer({
    required String id,
    required int expectedRevision,
    required String name,
    String? phone,
    String? whatsappPhone,
    String? address,
    String? notes,
  }) async {
    final result = await _client.rpc(
      'update_customer',
      params: {
        'p_id': id,
        'p_expected_revision': expectedRevision,
        'p_name': name,
        'p_phone': phone,
        'p_whatsapp_phone': whatsappPhone,
        'p_address': address,
        'p_notes': notes,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  RealtimeChannel subscribeToTables({
    required void Function() onChange,
    required void Function(RealtimeSubscribeStatus status, Object? error) onStatus,
  }) {
    final channel = _client.channel('lendos_lite_sync');
    for (final table in ['customers', 'loans', 'transactions']) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) => onChange(),
      );
    }
    return channel.subscribe(onStatus);
  }
}
