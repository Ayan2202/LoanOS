import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'src/loan_os_repository.dart';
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
      title: 'LendOS Lite',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0F766E)),
        useMaterial3: true,
      ),
      home: const HomeGate(),
    );
  }
}

class HomeGate extends ConsumerWidget {
  const HomeGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authAsync = ref.watch(authStateProvider);
    final session = authAsync.asData?.value.session ??
        ref.watch(supabaseClientProvider).auth.currentSession;

    if (session == null) {
      return const _SignInScreen();
    }
    return _DashboardScreen(session: session);
  }
}

class _SignInScreen extends ConsumerStatefulWidget {
  const _SignInScreen();

  @override
  ConsumerState<_SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<_SignInScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(supabaseClientProvider).auth.signInWithPassword(
            email: _emailController.text.trim(),
            password: _passwordController.text,
          );
    } on AuthException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('LendOS Lite — Operator Sign In')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            margin: const EdgeInsets.all(16),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Sign in with an allowlisted operator account',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _emailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passwordController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Password',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _loading ? null : _signIn,
                    child: _loading
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Sign In'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashboardScreen extends ConsumerStatefulWidget {
  const _DashboardScreen({required this.session});

  final Session session;

  @override
  ConsumerState<_DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<_DashboardScreen> {
  RealtimeChannel? _channel;
  String _realtimeStatus = 'Connecting...';
  DateTime? _lastSyncedAt;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _customers = const [];
  List<Map<String, dynamic>> _loans = const [];
  List<Map<String, dynamic>> _transactions = const [];

  @override
  void initState() {
    super.initState();
    _subscribeAndFetch();
  }

  @override
  void dispose() {
    _channel?.unsubscribe();
    super.dispose();
  }

  void _subscribeAndFetch() {
    final repo = ref.read(loanOsRepositoryProvider);
    _channel = repo.subscribeToTables(
      onChange: _refreshAll,
      onStatus: (status, error) {
        if (!mounted) return;
        setState(() {
          _realtimeStatus = error == null ? status.name : 'Error: $error';
        });
      },
    );
    _refreshAll();
  }

  Future<void> _refreshAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(loanOsRepositoryProvider);
      final results = await Future.wait([
        repo.fetchCustomers(),
        repo.fetchLoans(),
        repo.fetchTransactions(),
      ]);
      if (!mounted) return;
      setState(() {
        _customers = results[0];
        _loans = results[1];
        _transactions = results[2];
        _lastSyncedAt = DateTime.now();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showCustomerDialog({Map<String, dynamic>? existing}) async {
    final nameCtrl = TextEditingController(text: existing?['name'] as String? ?? '');
    final phoneCtrl = TextEditingController(text: existing?['phone'] as String? ?? '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'New Customer' : 'Edit Customer'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: phoneCtrl,
              decoration: const InputDecoration(labelText: 'Phone'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved != true || nameCtrl.text.trim().isEmpty) return;

    try {
      final repo = ref.read(loanOsRepositoryProvider);
      if (existing == null) {
        await repo.createCustomer(
          name: nameCtrl.text.trim(),
          phone: phoneCtrl.text.trim(),
        );
      } else {
        await repo.updateCustomer(
          id: existing['id'] as String,
          expectedRevision: (existing['revision'] as num).toInt(),
          name: nameCtrl.text.trim(),
          phone: phoneCtrl.text.trim(),
        );
      }
      await _refreshAll();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to save customer: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('LendOS Lite'),
          actions: [
            IconButton(
              tooltip: 'Refresh',
              onPressed: _refreshAll,
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: 'Sign out',
              onPressed: () => ref.read(supabaseClientProvider).auth.signOut(),
              icon: const Icon(Icons.logout),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Customers'),
              Tab(text: 'Loans'),
              Tab(text: 'Transactions'),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _showCustomerDialog(),
          icon: const Icon(Icons.person_add_alt_1),
          label: const Text('Add Customer'),
        ),
        body: Column(
          children: [
            MaterialBanner(
              content: Text(
                'Operator: ${widget.session.user.email ?? widget.session.user.id} • '
                'Realtime: $_realtimeStatus'
                '${_lastSyncedAt != null ? ' • Synced ${_lastSyncedAt!.toLocal().toIso8601String().substring(11, 19)}' : ''}',
              ),
              actions: [
                TextButton(
                  onPressed: _refreshAll,
                  child: const Text('Sync'),
                ),
              ],
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _CustomersTab(
                    customers: _customers,
                    onEdit: (c) => _showCustomerDialog(existing: c),
                  ),
                  _LoansTab(loans: _loans),
                  _TransactionsTab(transactions: _transactions),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomersTab extends StatelessWidget {
  const _CustomersTab({required this.customers, required this.onEdit});

  final List<Map<String, dynamic>> customers;
  final void Function(Map<String, dynamic> customer) onEdit;

  @override
  Widget build(BuildContext context) {
    if (customers.isEmpty) {
      return const Center(child: Text('No customers yet. Tap Add Customer to create one.'));
    }
    return ListView.separated(
      itemCount: customers.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final c = customers[index];
        return ListTile(
          title: Text('${c['name']}'),
          subtitle: Text('Phone: ${c['phone'] ?? '—'} • rev ${c['revision']}'),
          trailing: IconButton(
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => onEdit(c),
          ),
        );
      },
    );
  }
}

class _LoansTab extends StatelessWidget {
  const _LoansTab({required this.loans});

  final List<Map<String, dynamic>> loans;

  @override
  Widget build(BuildContext context) {
    if (loans.isEmpty) {
      return const Center(child: Text('No loans recorded yet.'));
    }
    return ListView.separated(
      itemCount: loans.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final l = loans[index];
        return ListTile(
          title: Text('${l['loan_number']} (${l['status']})'),
          subtitle: Text(
            'Principal: ${l['original_principal_paise']} paise • '
            'Rate: ${l['rate_percent']}% (${l['rate_period']})',
          ),
        );
      },
    );
  }
}

class _TransactionsTab extends StatelessWidget {
  const _TransactionsTab({required this.transactions});

  final List<Map<String, dynamic>> transactions;

  @override
  Widget build(BuildContext context) {
    if (transactions.isEmpty) {
      return const Center(child: Text('No transactions recorded yet.'));
    }
    return ListView.separated(
      itemCount: transactions.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final t = transactions[index];
        return ListTile(
          title: Text('${t['event_type']} • ${t['amount_paise']} paise'),
          subtitle: Text('Date: ${t['effective_date']} • Mode: ${t['payment_mode'] ?? '—'}'),
        );
      },
    );
  }
}
