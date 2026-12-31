import 'package:flutter_test/flutter_test.dart';
import 'package:lendos_lite/src/supabase_config.dart';

void main() {
  test('SupabaseConfig has LoanOS project defaults', () {
    expect(
      SupabaseConfig.url,
      'https://mayxcqyitnwdggcqkskc.supabase.co',
    );
    expect(SupabaseConfig.publishableKey, isNotEmpty);
  });
}
