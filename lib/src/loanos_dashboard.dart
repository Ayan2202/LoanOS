import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'loan_os_repository.dart';
import 'supabase_config.dart';
import 'loanos_theme.dart';

typedef RowData = Map<String, dynamic>;

// Integer paise stays exact; formatting does not use double division.
String loanOsMoney(int paise) {
  final n = paise.abs();
  final digits = (n ~/ 100).toString();
  var grouped = digits;
  if (digits.length > 3) {
    final tail = digits.substring(digits.length - 3);
    var head = digits.substring(0, digits.length - 3);
    final groups = <String>[tail];
    while (head.length > 2) {
      groups.insert(0, head.substring(head.length - 2));
      head = head.substring(0, head.length - 2);
    }
    groups.insert(0, head);
    grouped = groups.join(',');
  }
  return '${paise < 0 ? '-' : ''}₹$grouped.${(n % 100).toString().padLeft(2, '0')}';
}

int? loanOsParsePaise(String value) {
  final m = RegExp(r'^(\d{1,10})(?:\.(\d{1,2}))?$').firstMatch(value.trim());
  if (m == null) return null;
  final n = int.parse(m[1]!) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
  return n > 0 ? n : null;
}

int _p(RowData row, String key) => (row[key] as num?)?.toInt() ?? 0;
String _s(RowData row, String key) => row[key]?.toString() ?? '';
String _pretty(String s) => s.replaceAll('_', ' ').toLowerCase();
String _date(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime _istNow() =>
    DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));

class LoanOsDashboard extends ConsumerStatefulWidget {
  const LoanOsDashboard({super.key, required this.session});
  final Session session;
  @override
  ConsumerState<LoanOsDashboard> createState() => _LoanOsDashboardState();
}

class _LoanOsDashboardState extends ConsumerState<LoanOsDashboard>
    with WidgetsBindingObserver {
  final _search = TextEditingController();
  RealtimeChannel? _channel;
  Timer? _debounce;
  bool _busy = true,
      _authorized = false,
      _privacy = false,
      _simple = false,
      _refreshQueued = false;
  bool _fetching = false;
  String? _error;
  String _sync = 'Connecting';
  DateTime? _last;
  int _tab = 0;
  String _status = 'all';
  DateTimeRange? _range;
  List<RowData> _customers = [], _loans = [], _events = [];
  SupabaseClient get _client => ref.read(supabaseClientProvider);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _channel?.unsubscribe();
    _search.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _start() async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (await _client.rpc('loanos_operator_access') != true) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = 'This account is not an approved operator.';
          });
        }
        return;
      }
      if (!mounted) return;
      setState(() => _authorized = true);
      _channel = ref
          .read(loanOsRepositoryProvider)
          .subscribeToTables(
            onChange: () {
              _debounce?.cancel();
              _debounce = Timer(
                const Duration(milliseconds: 400),
                () => unawaited(_refresh()),
              );
            },
            onStatus: (status, error) {
              if (!mounted) return;
              setState(
                () => _sync = error == null && status.name == 'subscribed'
                    ? 'Live'
                    : 'Reconnecting',
              );
              if (status.name == 'subscribed') unawaited(_refresh());
            },
          );
      await _refresh();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Access could not be verified. Check the database setup and connection.';
        });
      }
    }
  }

  Future<List<RowData>> _all(String table, String order) async {
    final result = <RowData>[];
    for (var offset = 0; ; offset += 500) {
      final page = await _client
          .from(table)
          .select()
          .order(order)
          .range(offset, offset + 499);
      result.addAll(List<RowData>.from(page));
      if (page.length < 500) return result;
    }
  }

  Future<void> _refresh() async {
    if (!_authorized || !mounted) return;
    if (_fetching) {
      _refreshQueued = true;
      return;
    }
    _fetching = true;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (await _client.rpc('loanos_operator_access') != true) {
        if (mounted) {
          setState(() {
            _authorized = false;
            _customers = [];
            _loans = [];
            _events = [];
            _error = 'Operator access revoked.';
          });
        }
        return;
      }
      final data = await Future.wait([
        _all('customers', 'id'),
        _all('loans', 'id'),
        _all('transactions', 'event_seq'),
      ]);
      if (!mounted) return;
      final session = _client.auth.currentSession;
      if (session?.user.id != widget.session.user.id) return;
      setState(() {
        _customers = data[0];
        _loans = data[1];
        _events = data[2];
        _last = DateTime.now();
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not refresh. Information may be out of date.',
        );
      }
    } finally {
      _fetching = false;
      if (mounted) setState(() => _busy = false);
      if (_refreshQueued) {
        _refreshQueued = false;
        unawaited(_refresh());
      }
    }
  }

  String _money(int n) => _privacy ? '••••••' : loanOsMoney(n);
  String _customer(String id) =>
      _customers
          .where((x) => x['id'] == id)
          .map((x) => _s(x, 'name'))
          .firstOrNull ??
      'Unknown customer';
  String _loanName(String id) =>
      _loans
          .where((x) => x['id'] == id)
          .map((x) => _s(x, 'loan_number'))
          .firstOrNull ??
      'General';
  List<RowData> get _activeCustomers =>
      _customers.where((r) => r['archived_at'] == null).toList()
        ..sort((a, b) => _s(a, 'name').compareTo(_s(b, 'name')));
  bool _match(String s) =>
      s.toLowerCase().contains(_search.text.trim().toLowerCase());
  List<RowData> get _periodEvents => _events.where((r) {
    final d = _s(r, 'effective_date');
    return _range == null ||
        (d.compareTo(_date(_range!.start)) >= 0 &&
            d.compareTo(_date(_range!.end)) <= 0);
  }).toList();
  void _changeTab(int value) => setState(() {
    _tab = value;
    _search.clear();
    _status = 'all';
  });
  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _editCustomer([RowData? existing]) async {
    if (_busy || _error != null) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _CustomerEditor(existing: existing),
    );
    if (saved == true) await _refresh();
  }

  Future<void> _draft() async {
    if (_busy || _error != null) return;
    if (_activeCustomers.isEmpty) {
      _message('Create a customer before preparing a loan draft.');
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _LoanDraftEditor(customers: _activeCustomers),
    );
    if (saved == true) {
      _changeTab(2);
      await _refresh();
    }
  }

  Widget _panel(
    Widget content, {
    EdgeInsets padding = const EdgeInsets.all(18),
  }) => Container(
    padding: padding,
    margin: const EdgeInsets.only(bottom: 12),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .94),
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: const Color(0xFFE1E5F1)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x09111A32),
          blurRadius: 18,
          offset: Offset(0, 5),
        ),
      ],
    ),
    child: content,
  );
  Widget _empty(String message) => _panel(
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 25),
      child: Center(child: Text(message, textAlign: TextAlign.center)),
    ),
  );
  Widget _heading(String title, String subtitle) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: LoanOsTheme.navy,
          ),
        ),
        const SizedBox(height: 5),
        Text(subtitle, style: const TextStyle(color: LoanOsTheme.muted)),
      ],
    ),
  );
  Widget _metric(String title, String value, IconData icon, Color color) =>
      _panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(height: 12),
            Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 23),
              maxLines: 2,
            ),
            const SizedBox(height: 4),
            Text(title, style: const TextStyle(color: LoanOsTheme.muted)),
          ],
        ),
      );
  Widget _overview() {
    final active = _loans.where((r) => r['status'] == 'active').toList();
    final draft = _loans.where((r) => r['status'] == 'draft').length;
    final original = active.fold<int>(
      0,
      (a, r) => a + _p(r, 'original_principal_paise'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            gradient: LoanOsTheme.gradient,
            borderRadius: BorderRadius.circular(25),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'LoanOS',
                style: TextStyle(
                  color: Color(0xFFC8CAFF),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Your lending workspace',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 9),
              Text(
                _last == null
                    ? 'Waiting for verified data'
                    : 'Last synced ${_last!.toLocal().toString().substring(0, 16)}',
                style: const TextStyle(color: Color(0xFFE1E1FF)),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: _privacy || _busy || _error != null
                        ? null
                        : _editCustomer,
                    icon: const Icon(Icons.person_add_alt_1),
                    label: const Text('Add customer'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white60),
                    ),
                    onPressed: _privacy || _busy || _error != null
                        ? null
                        : _draft,
                    icon: const Icon(Icons.add),
                    label: const Text('Loan draft'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (_, box) => Wrap(
            spacing: 12,
            runSpacing: 0,
            children: [
              for (final w in [
                _metric(
                  'Customers',
                  '${_activeCustomers.length}',
                  Icons.people_outline,
                  LoanOsTheme.indigo,
                ),
                _metric(
                  'Active loans',
                  '${active.length}',
                  Icons.account_balance_outlined,
                  LoanOsTheme.cyan,
                ),
                _metric(
                  'Original principal of active loans',
                  _money(original),
                  Icons.wallet_outlined,
                  LoanOsTheme.violet,
                ),
                _metric(
                  'Loan drafts',
                  '$draft',
                  Icons.edit_note,
                  LoanOsTheme.muted,
                ),
              ])
                SizedBox(
                  width: box.maxWidth < 340
                      ? box.maxWidth
                      : (box.maxWidth - 12) / 2,
                  child: w,
                ),
            ],
          ),
        ),
        if (!_simple) ...[
          _heading(
            'Recent ledger activity',
            'Recorded events, not estimated balances',
          ),
          if (_events.isEmpty)
            _empty('No ledger events yet.')
          else
            ..._events.reversed.take(5).map(_eventTile),
        ],
      ],
    );
  }

  Widget _searchField(String hint) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextField(
      controller: _search,
      enabled: !_privacy,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search),
        hintText: hint,
        suffixIcon: IconButton(
          onPressed: () => setState(_search.clear),
          icon: const Icon(Icons.clear),
        ),
      ),
    ),
  );
  Widget _customersPage() {
    final rows = _activeCustomers
        .where((r) => _match('${r['name']} ${r['phone'] ?? ''}'))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('Customers', 'Find a borrower and view their loans'),
        _searchField('Search name or phone'),
        if (rows.isEmpty) _empty('No matching customers.'),
        ...rows.map(
          (r) => _panel(
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: const Color(0xFFE7E7FF),
                child: Text(
                  _privacy
                      ? '•'
                      : _s(r, 'name').isEmpty
                      ? '?'
                      : _s(r, 'name')[0].toUpperCase(),
                ),
              ),
              title: Text(
                _privacy ? 'Hidden customer' : _s(r, 'name'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                '${_privacy ? '••••' : r['phone'] ?? 'No phone'} · ${_loans.where((l) => l['customer_id'] == r['id']).length} loans',
              ),
              onTap: _privacy ? null : () => _customerDetails(r),
              trailing: IconButton(
                tooltip: 'Edit customer',
                onPressed: _privacy || _busy || _error != null
                    ? null
                    : () => _editCustomer(r),
                icon: const Icon(Icons.edit_outlined),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _customerDetails(RowData r) {
    final loans = _loans.where((l) => l['customer_id'] == r['id']).toList();
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(_s(r, 'name')),
        content: SizedBox(
          width: 470,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Phone: ${r['phone'] ?? '—'}'),
                Text('Address: ${r['address'] ?? '—'}'),
                Text('Notes: ${r['notes'] ?? '—'}'),
                const Divider(),
                const Text(
                  'Loans',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                if (loans.isEmpty) const Text('No loans yet'),
                ...loans.map((l) => _loanTile(l)),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _loanTile(RowData l) => _panel(
    ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const CircleAvatar(child: Icon(Icons.account_balance_outlined)),
      title: Text(_privacy ? 'Hidden loan' : _s(l, 'loan_number')),
      subtitle: Text(
        '${_privacy ? 'Hidden customer' : _customer(_s(l, 'customer_id'))}\n${_pretty(_s(l, 'status'))} · ${_privacy ? '•••' : l['rate_percent']}% ${l['rate_period']}\nFirst scheduled date: ${l['first_due_date']}',
      ),
      isThreeLine: true,
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 110),
        child: Text(
          _money(_p(l, 'original_principal_paise')),
          textAlign: TextAlign.end,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
    ),
  );
  Widget _loansPage() {
    final rows = _loans
        .where(
          (r) =>
              (_status == 'all' || r['status'] == _status) &&
              _match('${r['loan_number']} ${_customer(_s(r, 'customer_id'))}'),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'Loans',
          'Original contract principal · drafts are not disbursed',
        ),
        _searchField('Search loan or customer'),
        Wrap(
          spacing: 8,
          children: ['all', 'draft', 'active', 'closed', 'written_off']
              .map(
                (s) => ChoiceChip(
                  label: Text(_pretty(s)),
                  selected: _status == s,
                  onSelected: (_) => setState(() => _status = s),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 14),
        if (rows.isEmpty) _empty('No matching loans.'),
        ...rows.map(_loanTile),
      ],
    );
  }

  Widget _eventTile(RowData r) => _panel(
    ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(
        Icons.receipt_long_outlined,
        color: LoanOsTheme.indigo,
      ),
      title: Text(
        _pretty(_s(r, 'event_type')),
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${r['effective_date']} · ${r['payment_mode'] ?? 'Non-cash'}\n${_privacy ? 'Hidden loan' : _loanName(_s(r, 'loan_id'))}',
      ),
      isThreeLine: true,
      onTap: _privacy ? null : () => _eventDetail(r),
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 110),
        child: Text(
          _money(_p(r, 'amount_paise')),
          textAlign: TextAlign.end,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
    ),
  );
  void _eventDetail(RowData r) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_pretty(_s(r, 'event_type'))),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Sequence: ${r['event_seq']}'),
                Text('Date: ${r['effective_date']}'),
                Text('Mode: ${r['payment_mode'] ?? '—'}'),
                Text('Reference: ${r['payment_reference'] ?? '—'}'),
                const Divider(),
                for (final e in [
                  'amount_paise',
                  'principal_paise',
                  'interest_paise',
                  'fee_paise',
                  'advance_paise',
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(_pretty(e.replaceAll('_paise', ''))),
                        ),
                        Text(_money(_p(r, e))),
                      ],
                    ),
                  ),
                Text('Notes: ${r['notes'] ?? '—'}'),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _preset(String period) {
    final now = _istNow();
    final end = DateTime(now.year, now.month, now.day);
    final start = switch (period) {
      'Today' => end,
      'Week' => end.subtract(Duration(days: end.weekday - 1)),
      'Month' => DateTime(end.year, end.month),
      'Year' => DateTime(end.year),
      'FY' => DateTime(end.month >= 4 ? end.year : end.year - 1, 4),
      _ => end,
    };
    setState(() => _range = DateTimeRange(start: start, end: end));
  }

  Widget _presets() => Wrap(
    spacing: 7,
    runSpacing: 4,
    children: [
      for (final period in ['Today', 'Week', 'Month', 'Year', 'FY'])
        ActionChip(label: Text(period), onPressed: () => _preset(period)),
    ],
  );
  Future<void> _pickRange() async {
    final now = _istNow();
    final d = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(now.year + 5),
      initialDateRange: _range,
    );
    if (d != null && mounted) setState(() => _range = d);
  }

  Widget _transactionsPage() {
    final rows = _periodEvents
        .where(
          (r) => _match(
            '${r['event_type']} ${r['payment_reference'] ?? ''} ${_loanName(_s(r, 'loan_id'))}',
          ),
        )
        .toList()
        .reversed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('Ledger', 'Immutable recorded events'),
        _searchField('Search event, reference or loan'),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _pickRange,
              icon: const Icon(Icons.date_range),
              label: Text(
                _range == null
                    ? 'All dates'
                    : '${_date(_range!.start)} – ${_date(_range!.end)}',
              ),
            ),
            if (_range != null)
              TextButton(
                onPressed: () => setState(() => _range = null),
                child: const Text('Clear'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (rows.isEmpty) _empty('No matching transactions.'),
        ...rows.map(_eventTile),
      ],
    );
  }

  Widget _reportsPage() {
    final grouped = <String, int>{};
    for (final r in _periodEvents) {
      final type = _s(r, 'event_type');
      grouped[type] = (grouped[type] ?? 0) + _p(r, 'amount_paise');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'Reports',
          'Gross event totals by type · not profit or net cash flow',
        ),
        _presets(),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _pickRange,
              icon: const Icon(Icons.date_range),
              label: Text(
                _range == null
                    ? 'All dates'
                    : '${_date(_range!.start)} – ${_date(_range!.end)}',
              ),
            ),
            if (_range != null)
              TextButton(
                onPressed: () => setState(() => _range = null),
                child: const Text('Clear'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (grouped.isEmpty) _empty('No events in this period'),
        ...grouped.entries.map(
          (e) => _panel(
            Row(
              children: [
                Expanded(child: Text(_pretty(e.key))),
                Text(
                  _money(e.value),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        ),
        const Text(
          'Reversals are listed separately. Outstanding principal, interest dues and profit require the approved financial engine.',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    const labels = ['Overview', 'Customers', 'Loans', 'Ledger', 'Reports'];
    const icons = [
      Icons.dashboard_outlined,
      Icons.people_outline,
      Icons.wallet_outlined,
      Icons.receipt_long_outlined,
      Icons.bar_chart_outlined,
    ];
    return Theme(
      data: LoanOsTheme.light(),
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            'LoanOS',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          actions: [
            IconButton(
              tooltip: _privacy ? 'Reveal figures' : 'Hide names and figures',
              onPressed: () => setState(() {
                _privacy = !_privacy;
                _search.clear();
              }),
              icon: Icon(_privacy ? Icons.visibility_off : Icons.visibility),
            ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _busy ? null : (_authorized ? _refresh : _start),
              icon: const Icon(Icons.refresh),
            ),
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'simple') {
                  setState(() => _simple = !_simple);
                } else if (v == 'logout') {
                  unawaited(_client.auth.signOut());
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'simple',
                  child: Text(_simple ? 'Full overview' : 'Simple overview'),
                ),
                const PopupMenuItem(value: 'logout', child: Text('Sign out')),
              ],
            ),
          ],
        ),
        bottomNavigationBar: !wide && _authorized
            ? NavigationBar(
                selectedIndex: _tab,
                onDestinationSelected: _changeTab,
                destinations: [
                  for (var i = 0; i < labels.length; i++)
                    NavigationDestination(
                      icon: Icon(icons[i]),
                      label: labels[i],
                    ),
                ],
              )
            : null,
        floatingActionButton:
            _authorized &&
                !_privacy &&
                !_busy &&
                _error == null &&
                (_tab == 1 || _tab == 2)
            ? FloatingActionButton.extended(
                onPressed: _tab == 1 ? _editCustomer : _draft,
                icon: const Icon(Icons.add),
                label: Text(_tab == 1 ? 'Add customer' : 'Loan draft'),
              )
            : null,
        body: SafeArea(
          child: Column(
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
              if (_authorized)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.circle,
                        size: 10,
                        color: _sync == 'Live' && _error == null
                            ? Colors.teal
                            : Colors.orange,
                      ),
                      const SizedBox(width: 7),
                      Text(_error != null ? 'Stale data' : _sync),
                      const Spacer(),
                      if (_privacy) const Text('Privacy on'),
                    ],
                  ),
                ),
              Expanded(
                child: !_authorized
                    ? Center(
                        child: Text(
                          _busy ? 'Verifying operator…' : 'Access unavailable',
                        ),
                      )
                    : Row(
                        children: [
                          if (wide)
                            NavigationRail(
                              selectedIndex: _tab,
                              onDestinationSelected: _changeTab,
                              labelType: NavigationRailLabelType.all,
                              destinations: [
                                for (var i = 0; i < labels.length; i++)
                                  NavigationRailDestination(
                                    icon: Icon(icons[i]),
                                    label: Text(labels[i]),
                                  ),
                              ],
                            ),
                          Expanded(
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 1050,
                                ),
                                child: ListView(
                                  padding: const EdgeInsets.fromLTRB(
                                    18,
                                    12,
                                    18,
                                    90,
                                  ),
                                  children: [
                                    switch (_tab) {
                                      0 => _overview(),
                                      1 => _customersPage(),
                                      2 => _loansPage(),
                                      3 => _transactionsPage(),
                                      _ => _reportsPage(),
                                    },
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CustomerEditor extends ConsumerStatefulWidget {
  const _CustomerEditor({this.existing});
  final RowData? existing;
  @override
  ConsumerState<_CustomerEditor> createState() => _CustomerEditorState();
}

class _CustomerEditorState extends ConsumerState<_CustomerEditor> {
  final _form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _fields = {
    for (final key in ['name', 'phone', 'whatsapp_phone', 'address', 'notes'])
      key: TextEditingController(text: widget.existing?[key]?.toString() ?? ''),
  };
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    String value(String key) => _fields[key]!.text.trim();
    try {
      final repo = ref.read(loanOsRepositoryProvider);
      if (widget.existing == null) {
        await repo.createCustomer(
          name: value('name'),
          phone: value('phone'),
          whatsappPhone: value('whatsapp_phone'),
          address: value('address'),
          notes: value('notes'),
        );
      } else {
        await repo.updateCustomer(
          id: _s(widget.existing!, 'id'),
          expectedRevision: _p(widget.existing!, 'revision'),
          name: value('name'),
          phone: value('phone'),
          whatsappPhone: value('whatsapp_phone'),
          address: value('address'),
          notes: value('notes'),
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Save failed. Refresh before retrying to avoid duplicates or stale changes.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.existing == null ? 'New customer' : 'Edit customer'),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final e in _fields.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextFormField(
                    controller: e.value,
                    enabled: !_saving,
                    decoration: InputDecoration(labelText: _pretty(e.key)),
                    validator: e.key == 'name'
                        ? (v) => (v ?? '').trim().isEmpty
                              ? 'Enter a customer name'
                              : null
                        : null,
                  ),
                ),
              if (_error != null)
                Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: Text(_saving ? 'Saving…' : 'Save'),
      ),
    ],
  );
}

class _LoanDraftEditor extends ConsumerStatefulWidget {
  const _LoanDraftEditor({required this.customers});
  final List<RowData> customers;
  @override
  ConsumerState<_LoanDraftEditor> createState() => _LoanDraftEditorState();
}

class _LoanDraftEditorState extends ConsumerState<_LoanDraftEditor> {
  final _form = GlobalKey<FormState>();
  final _number = TextEditingController(),
      _principal = TextEditingController(),
      _rate = TextEditingController(),
      _installment = TextEditingController();
  String? _customer, _period, _repayment, _method, _policy, _basis;
  DateTime? _loanDate, _firstDue;
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    _number.dispose();
    _principal.dispose();
    _rate.dispose();
    _installment.dispose();
    super.dispose();
  }

  Widget _choice(
    String label,
    String? value,
    List<String> options,
    void Function(String?) onChange,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: options
          .map((v) => DropdownMenuItem(value: v, child: Text(_pretty(v))))
          .toList(),
      onChanged: _saving ? null : onChange,
      validator: (v) => v == null ? 'Choose $label' : null,
    ),
  );
  Widget _field(
    String label,
    TextEditingController c, {
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: c,
      enabled: !_saving,
      decoration: InputDecoration(labelText: label),
      validator: validator,
    ),
  );
  Future<void> _pick(bool first) async {
    final d = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
      initialDate: (first ? _firstDue : _loanDate) ?? _istNow(),
    );
    if (d != null && mounted) {
      setState(() {
        if (first) {
          _firstDue = d;
        } else {
          _loanDate = d;
        }
      });
    }
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_loanDate == null ||
        _firstDue == null ||
        !_firstDue!.isAfter(_loanDate!)) {
      setState(
        () => _error = 'Choose a first due date after the proposed loan date.',
      );
      return;
    }
    if (_method == 'flat' && _policy != 'flat' ||
        _method == 'reducing' && _policy == 'flat') {
      setState(
        () => _error = 'Interest method and reduction policy are incompatible.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(supabaseClientProvider)
          .rpc(
            'loanos_create_loan_draft',
            params: {
              'p_customer_id': _customer,
              'p_loan_number': _number.text.trim(),
              'p_principal_paise': loanOsParsePaise(_principal.text),
              'p_loan_date': _date(_loanDate!),
              'p_first_due': _date(_firstDue!),
              'p_rate': _rate.text.trim(),
              'p_period': _period,
              'p_repayment': _repayment,
              'p_method': _method,
              'p_policy': _policy,
              'p_basis': _basis,
              'p_installment_paise': _installment.text.trim().isEmpty
                  ? null
                  : loanOsParsePaise(_installment.text),
            },
          );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Draft not confirmed. Check the loan number, fields and connection; refresh before retrying.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Prepare loan draft'),
    content: SizedBox(
      width: 500,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Planning only. No money is disbursed and no interest or dues are posted.',
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: _customer,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Customer'),
                items: widget.customers
                    .map(
                      (c) => DropdownMenuItem(
                        value: _s(c, 'id'),
                        child: Text(
                          _s(c, 'name'),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _customer = v),
                validator: (v) => v == null ? 'Choose a customer' : null,
              ),
              const SizedBox(height: 12),
              _field(
                'Unique loan number',
                _number,
                validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
              ),
              _field(
                'Principal (₹)',
                _principal,
                validator: (v) => loanOsParsePaise(v ?? '') == null
                    ? 'Enter a valid positive amount'
                    : null,
              ),
              _field(
                'Contract rate (%)',
                _rate,
                validator: (v) =>
                    RegExp(r'^\d{1,6}(\.\d{1,8})?$').hasMatch((v ?? '').trim())
                    ? null
                    : 'Enter a valid decimal rate',
              ),
              _choice('Rate period', _period, [
                'monthly',
                'annual',
              ], (v) => setState(() => _period = v)),
              _choice('Repayment type', _repayment, [
                'interest_only',
                'fixed_principal',
                'reducing_emi',
                'flat_installment',
              ], (v) => setState(() => _repayment = v)),
              _choice('Interest method', _method, [
                'reducing',
                'flat',
              ], (v) => setState(() => _method = v)),
              _choice('Reduction policy', _policy, [
                'immediate',
                'next_cycle',
                'flat',
              ], (v) => setState(() => _policy = v)),
              _choice('Day basis', _basis, [
                'actual_cycle',
                'fixed_30',
              ], (v) => setState(() => _basis = v)),
              _field(
                'Proposed installment (₹, optional)',
                _installment,
                validator: (v) =>
                    (v ?? '').trim().isEmpty || loanOsParsePaise(v!) != null
                    ? null
                    : 'Enter a positive amount',
              ),
              OutlinedButton(
                onPressed: _saving ? null : () => _pick(false),
                child: Text(
                  _loanDate == null
                      ? 'Choose proposed disbursement date'
                      : _date(_loanDate!),
                ),
              ),
              OutlinedButton(
                onPressed: _saving ? null : () => _pick(true),
                child: Text(
                  _firstDue == null
                      ? 'Choose first scheduled date'
                      : _date(_firstDue!),
                ),
              ),
              if (_error != null)
                Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: Text(_saving ? 'Saving…' : 'Save draft'),
      ),
    ],
  );
}
