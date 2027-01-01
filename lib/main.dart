import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'src/auth/login_page.dart';
import 'src/loanos_dashboard.dart';
import 'src/loanos_theme.dart';
import 'src/supabase_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: SupabaseConfig.url,
    publishableKey: SupabaseConfig.publishableKey,
  );

  runApp(const ProviderScope(child: LendOsApp()));
}

class LendOsApp extends StatelessWidget {
  const LendOsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LoanOS',
      debugShowCheckedModeBanner: false,
      theme: LoanOsTheme.light(),
      home: const HomeGate(),
    );
  }
}

class HomeGate extends ConsumerWidget {
  const HomeGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authAsync = ref.watch(authStateProvider);
    final session = authAsync.hasValue
        ? authAsync.value?.session
        : ref.watch(supabaseClientProvider).auth.currentSession;

    if (session == null) {
      return const LoginPage();
    }
    return LoanOsDashboard(
      key: ValueKey(session.user.id),
      session: session,
    );
  }
}
