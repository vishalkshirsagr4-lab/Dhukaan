import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart';
import 'data/local_database.dart';
import 'screens/inventory_page.dart';
import 'screens/auth_page.dart';
import 'screens/voice_notes_page.dart';
import 'screens/billing_page.dart';
import 'screens/audit_page.dart';
import 'screens/reminders_page.dart';
import 'screens/sync_page.dart';
import 'screens/reports_page.dart';
import 'screens/customer_detail_page.dart';
import 'data/sync_service.dart';
import 'data/encrypted_backup_service.dart';
import 'data/merchant_repository.dart';
import 'data/network_sync_monitor.dart';
import 'widgets/voice_assistant_card.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DhukaanApp());
}

class DhukaanApp extends StatelessWidget {
  const DhukaanApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF146B55);
    return MaterialApp(
      title: 'Dhukaan',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: seed),
        scaffoldBackgroundColor: const Color(0xFFF6F8F6),
        appBarTheme: const AppBarTheme(centerTitle: false, elevation: 0),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          filled: true,
          fillColor: Colors.white,
        ),
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    _checkSession();
  }

  Future<void> _checkSession() async {
    // Restore the saved session locally. This does not require internet, and
    // refreshAuthState selects the matching merchant-scoped SQLite database.
    // A missing/invalid local session returns the user to the sign-in screen.
    try {
      await SyncService.instance.refreshAuthState();
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return ValueListenableBuilder<bool>(
      valueListenable: SyncService.instance.authState,
      builder: (context, authenticated, _) {
        return authenticated ? const DashboardPage() : const AuthPage();
      },
    );
  }
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage>
    with WidgetsBindingObserver {
  int _tab = 0;
  int _receivable = 0;
  int _customers = 0;
  int _todaySales = 0;
  bool _loading = true;
  Timer? _cloudBackupTimer;
  bool _cloudBackupPreparing = false;
  bool _cloudBackupRequested = false;
  bool _cloudBackupPrepared = false;
  NetworkSyncMonitor? _networkSyncMonitor;
  final _money =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    final connectivity = Connectivity();
    _networkSyncMonitor = NetworkSyncMonitor(
      changes: connectivity.onConnectivityChanged,
      currentConnectivity: connectivity.checkConnectivity,
      onReconnect: _runAutomaticCloudBackup,
    );
    unawaited(_networkSyncMonitor!.start());
    _cloudBackupTimer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => _runAutomaticCloudBackup(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cloudBackupTimer?.cancel();
    final networkSyncMonitor = _networkSyncMonitor;
    if (networkSyncMonitor != null) unawaited(networkSyncMonitor.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _runAutomaticCloudBackup();
    }
  }

  Future<void> _runAutomaticCloudBackup() async {
    if (_cloudBackupPreparing) {
      _cloudBackupRequested = true;
      return;
    }
    _cloudBackupPreparing = true;
    try {
      if (!await SyncService.instance.isAuthenticated) return;
      if (!_cloudBackupPrepared) {
        await EncryptedBackupService.instance.afterAuthentication();
        _cloudBackupPrepared = true;
      }
      await SyncService.instance.syncNow();
      if (await SyncService.instance.readableCloudSyncEnabled) {
        await SyncService.instance.uploadReadableSnapshot();
      }
      await EncryptedBackupService.instance.automaticBackupIfSafe();
    } catch (error) {
      debugPrint('Automatic cloud sync failed: $error');
    } finally {
      _cloudBackupPreparing = false;
      if (_cloudBackupRequested) {
        _cloudBackupRequested = false;
        unawaited(_runAutomaticCloudBackup());
      }
    }
  }

  Future<void> _refresh() async {
    final db = await LocalDatabase.instance.database;
    final customers = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM customers')) ??
        0;
    final receivable = Sqflite.firstIntValue(await db.rawQuery('''
      SELECT COALESCE(SUM(customer_balance), 0)
      FROM (
        SELECT SUM(CASE WHEN type='credit' THEN amount_paise ELSE -amount_paise END) AS customer_balance
        FROM ledger_entries
        GROUP BY customer_id
      )
      WHERE customer_balance > 0
    ''')) ?? 0;
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final sales = Sqflite.firstIntValue(await db.rawQuery(
          "SELECT COALESCE(SUM(subtotal_paise-discount_paise),0) FROM bills WHERE substr(created_at,1,10)=?",
          [today],
        )) ??
        0;
    if (!mounted) return;
    setState(() {
      _customers = customers;
      _receivable = receivable;
      _todaySales = sales;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _home(),
      CustomersPage(onChanged: _refresh),
      LedgerPage(onChanged: _refresh),
      const InventoryPage(),
      const BillingPage(),
      const ReportsPage(),
      const RemindersPage(),
      const AuditPage(),
      const SyncPage(),
      const VoiceNotesPage(),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [
          Icon(Icons.storefront_rounded, color: Color(0xFF146B55)),
          SizedBox(width: 9),
          Text('Dhukaan', style: TextStyle(fontWeight: FontWeight.w800)),
        ]),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Sign out',
            onPressed: _confirmSignOut,
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(builder: (context, constraints) {
              final wide = constraints.maxWidth >= 700;
              return Row(children: [
                if (wide)
                  NavigationRail(
                    selectedIndex: _tab,
                    onDestinationSelected: (value) =>
                        setState(() => _tab = value),
                    labelType: NavigationRailLabelType.all,
                    destinations: const [
                      NavigationRailDestination(
                          icon: Icon(Icons.dashboard_outlined),
                          selectedIcon: Icon(Icons.dashboard),
                          label: Text('Home')),
                      NavigationRailDestination(
                          icon: Icon(Icons.people_outline),
                          selectedIcon: Icon(Icons.people),
                          label: Text('Customers')),
                      NavigationRailDestination(
                          icon: Icon(Icons.receipt_long_outlined),
                          selectedIcon: Icon(Icons.receipt_long),
                          label: Text('Khata')),
                      NavigationRailDestination(
                          icon: Icon(Icons.inventory_2_outlined),
                          selectedIcon: Icon(Icons.inventory_2),
                          label: Text('Inventory')),
                      NavigationRailDestination(
                          icon: Icon(Icons.point_of_sale_outlined),
                          selectedIcon: Icon(Icons.point_of_sale),
                          label: Text('Billing')),
                      NavigationRailDestination(
                          icon: Icon(Icons.insert_chart_outlined),
                          selectedIcon: Icon(Icons.insert_chart),
                          label: Text('Reports')),
                      NavigationRailDestination(
                          icon: Icon(Icons.message_outlined),
                          selectedIcon: Icon(Icons.message),
                          label: Text('Reminders')),
                      NavigationRailDestination(
                          icon: Icon(Icons.history),
                          selectedIcon: Icon(Icons.history),
                          label: Text('Audit')),
                      NavigationRailDestination(
                          icon: Icon(Icons.sync),
                          selectedIcon: Icon(Icons.sync),
                          label: Text('Sync')),
                      NavigationRailDestination(
                          icon: Icon(Icons.mic_none),
                          selectedIcon: Icon(Icons.mic),
                          label: Text('Voice notes')),
                    ],
                  ),
                Expanded(child: pages[_tab]),
              ]);
            }),
      bottomNavigationBar: MediaQuery.sizeOf(context).width >= 700
          ? null
          : NavigationBar(
              // Keep the phone navigation focused. Secondary tools live in More.
              selectedIndex: const [0, 1, 3, 4].contains(_tab)
                  ? _tab == 4
                      ? 2
                      : _tab == 3
                          ? 3
                          : _tab
                  : 4,
              onDestinationSelected: (value) {
                const destinations = [0, 1, 4, 3];
                if (value < destinations.length) {
                  setState(() => _tab = destinations[value]);
                } else {
                  _openMore();
                }
              },
              destinations: const [
                NavigationDestination(
                    icon: Icon(Icons.dashboard_outlined),
                    selectedIcon: Icon(Icons.dashboard),
                    label: 'Home'),
                NavigationDestination(
                    icon: Icon(Icons.people_outline),
                    selectedIcon: Icon(Icons.people),
                    label: 'Customers'),
                NavigationDestination(
                    icon: Icon(Icons.point_of_sale_outlined),
                    selectedIcon: Icon(Icons.point_of_sale),
                    label: 'Billing'),
                NavigationDestination(
                    icon: Icon(Icons.inventory_2_outlined),
                    selectedIcon: Icon(Icons.inventory_2),
                    label: 'Stock'),
                NavigationDestination(
                    icon: Icon(Icons.grid_view_rounded),
                    selectedIcon: Icon(Icons.grid_view),
                    label: 'More'),
              ],
            ),
    );
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text(
          'You will need your mobile number and password to sign in again. Your saved shop records on this device will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await SyncService.instance.signOut();
    }
  }

  Future<void> _openMore() async {
    final destinations =
        <({int index, String title, IconData icon, String subtitle})>[
      (
        index: 2,
        title: 'Khata',
        icon: Icons.receipt_long_outlined,
        subtitle: 'Customer credit and payments'
      ),
      (
        index: 5,
        title: 'Reports',
        icon: Icons.insert_chart_outlined,
        subtitle: 'Sales and stock overview'
      ),
      (
        index: 6,
        title: 'Reminders',
        icon: Icons.message_outlined,
        subtitle: 'Prepare payment reminders'
      ),
      (
        index: 7,
        title: 'Activity',
        icon: Icons.history,
        subtitle: 'Audit history'
      ),
      (
        index: 8,
        title: 'Cloud sync',
        icon: Icons.sync,
        subtitle: 'Account and sync settings'
      ),
      (
        index: 9,
        title: 'Voice notes',
        icon: Icons.mic_none,
        subtitle: 'Kannada, Hindi and English speech to text'
      ),
    ];
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Text('More tools',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            for (final item in destinations)
              ListTile(
                leading: Icon(item.icon),
                title: Text(item.title),
                subtitle: Text(item.subtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(sheetContext);
                  setState(() => _tab = item.index);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _home() => RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                    colors: [Color(0xFF146B55), Color(0xFF23866B)]),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('TOTAL TO RECEIVE',
                        style: TextStyle(
                            color: Colors.white70,
                            letterSpacing: 1.1,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text(_money.format(_receivable / 100),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 30,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    const Text('Outstanding customer balance',
                        style: TextStyle(color: Colors.white70)),
                  ]),
            ),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                  child: _stat(
                      'Customers',
                      '$_customers',
                      Icons.people_alt_outlined,
                      onTap: () => setState(() => _tab = 1))),
              const SizedBox(width: 12),
              Expanded(
                  child: _stat(
                      "Today's credit",
                      _money.format(_todaySales / 100),
                      Icons.trending_up_rounded)),
            ]),
            const SizedBox(height: 16),
            VoiceAssistantCard(
              onOpenSection: (index) => setState(() => _tab = index),
              onChanged: _refresh,
            ),
            const SizedBox(height: 20),
            const Text('Quick actions',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            _action(Icons.person_add_alt_1, 'Add customer',
                'Create a customer account', () => setState(() => _tab = 1)),
            _action(Icons.add_card, 'Add khata entry',
                'Record credit or payment', () => setState(() => _tab = 2)),
            _action(
                Icons.point_of_sale,
                'Create bill',
                'Sell products and update stock',
                () => setState(() => _tab = 4)),
            _action(
                Icons.message_outlined,
                'Payment reminders',
                'Prepare editable customer messages',
                () => setState(() => _tab = 6)),
            _action(
                Icons.history,
                'Activity history',
                'Review saved business actions',
                () => setState(() => _tab = 7)),
            _action(
                Icons.sync,
                'Cloud sync',
                'Review pending changes and sync status',
                () => setState(() => _tab = 8)),
            _action(
                Icons.mic_none,
                'Voice notes',
                'Dictate and save notes in Kannada, Hindi or English',
                () => setState(() => _tab = 9)),
            const SizedBox(height: 20),
            const Card(
                child: Padding(
              padding: EdgeInsets.all(16),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.offline_bolt_outlined, color: Color(0xFF146B55)),
                SizedBox(width: 12),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('Offline-first storage',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                      SizedBox(height: 4),
                      Text(
                          'Customer and khata records are stored on this device. The app stores changes locally and can send an authenticated sync queue to your configured API server.'),
                    ])),
              ]),
            )),
          ],
        ),
      );

  Widget _stat(String title, String value, IconData icon,
          {VoidCallback? onTap}) =>
      Card(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(icon, color: const Color(0xFF146B55)),
                if (onTap != null) const Spacer(),
                if (onTap != null)
                  const Icon(Icons.chevron_right, color: Color(0xFF146B55)),
              ]),
              const SizedBox(height: 12),
              Text(value,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 19)),
              Text(title, style: TextStyle(color: Colors.grey.shade600)),
            ]),
          ),
        ),
      );

  Widget _action(
          IconData icon, String title, String subtitle, VoidCallback onTap) =>
      Card(
        child: ListTile(
          leading: CircleAvatar(
              backgroundColor: const Color(0xFFE5F2ED),
              child: Icon(icon, color: const Color(0xFF146B55))),
          title:
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        ),
      );
}

class CustomersPage extends StatefulWidget {
  const CustomersPage({super.key, required this.onChanged});
  final Future<void> Function() onChanged;
  @override
  State<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends State<CustomersPage> {
  List<Map<String, Object?>> _items = [];
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    _search.addListener(_load);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = await LocalDatabase.instance.database;
    final rows = await db.query('customers',
        where: 'name LIKE ? OR phone LIKE ?',
        whereArgs: ['%${_search.text}%', '%${_search.text}%'],
        orderBy: 'name COLLATE NOCASE');
    if (mounted) setState(() => _items = rows);
  }

  Future<void> _addCustomer() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('New customer'),
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                    controller: name,
                    autofocus: true,
                    textCapitalization: TextCapitalization.words,
                    decoration:
                        const InputDecoration(labelText: 'Customer name')),
                const SizedBox(height: 12),
                TextField(
                    controller: phone,
                    keyboardType: TextInputType.phone,
                    decoration:
                        const InputDecoration(labelText: 'Phone (optional)')),
              ]),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Save')),
              ],
            ));
    if (ok == true && name.text.trim().isNotEmpty) {
      final db = await LocalDatabase.instance.database;
      final now = DateTime.now().toUtc().toIso8601String();
      await db.transaction((txn) async {
        final id = await txn.insert('customers', {
          'name': name.text.trim(),
          'phone': phone.text.trim(),
          'created_at': now
        });
        await LocalDatabase.instance.audit(
          txn,
          entityType: 'customer',
          entityId: id,
          action: 'created',
          details: 'Customer created',
          after: {'name': name.text.trim()},
          createdAt: now,
        );
        await txn.insert('sync_queue', {
          'operation_id': LocalDatabase.instance.newOperationId(),
          'entity_type': 'customer',
          'entity_id': '$id',
          'operation': 'create',
          'payload_json': jsonEncode(
              {'id': id, 'name': name.text.trim(), 'phone': phone.text.trim()}),
          'created_at': now
        });
      });
      await _load();
      await widget.onChanged();
    }
    name.dispose();
    phone.dispose();
  }

  Future<void> _viewCustomer(Map<String, Object?> customer) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CustomerDetailPage(
          customerId: customer['id'] as int,
        ),
      ),
    );
    await _load();
  }

  Future<void> _deleteCustomer(Map<String, Object?> customer) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete customer?'),
        content: Text(
          'Delete ${customer['name']}? Customers with khata entries or bills cannot be deleted, to protect financial history.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await MerchantRepository.instance.deleteCustomer(customer['id'] as int);
      await _load();
      await widget.onChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Customer deleted.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error.toString().replaceFirst('Bad state: ', ''),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: TextField(
                  controller: _search,
                  decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search customers'))),
          Expanded(
              child: _items.isEmpty
                  ? const Center(
                      child: Text('No customers yet. Add your first customer.'))
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: _items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final item = _items[index];
                        return Card(
                            child: ListTile(
                          leading: CircleAvatar(
                              child: Text((item['name'] as String).isNotEmpty
                                  ? (item['name'] as String)[0].toUpperCase()
                                  : '?')),
                          title: Text(item['name'] as String,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text((item['phone'] as String).isEmpty
                              ? 'No phone added'
                              : item['phone'] as String),
                          onTap: () => _viewCustomer(item),
                          trailing: IconButton(
                            tooltip: 'Delete customer',
                            onPressed: () => _deleteCustomer(item),
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ));
                      },
                    )),
        ]),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: _addCustomer,
            icon: const Icon(Icons.person_add),
            label: const Text('Add customer')),
      );
}

class LedgerPage extends StatefulWidget {
  const LedgerPage({super.key, required this.onChanged});
  final Future<void> Function() onChanged;
  @override
  State<LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends State<LedgerPage> {
  List<Map<String, Object?>> _entries = [];
  List<Map<String, Object?>> _customers = [];
  final _money =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = await LocalDatabase.instance.database;
    final customers =
        await db.query('customers', orderBy: 'name COLLATE NOCASE');
    final entries = await db.rawQuery('''
      SELECT ledger_entries.*, customers.name AS customer_name
      FROM ledger_entries JOIN customers ON customers.id=ledger_entries.customer_id
      ORDER BY ledger_entries.id DESC LIMIT 200
    ''');
    if (mounted)
      setState(() {
        _customers = customers;
        _entries = entries;
      });
  }

  Future<void> _addEntry() async {
    if (_customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Add a customer before creating a khata entry.')));
      return;
    }
    int customerId = _customers.first['id'] as int;
    String type = 'credit';
    final amount = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, setDialog) => AlertDialog(
                  title: const Text('New khata entry'),
                  content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    DropdownButtonFormField<int>(
                      initialValue: customerId,
                      decoration: const InputDecoration(labelText: 'Customer'),
                      items: _customers
                          .map((c) => DropdownMenuItem(
                              value: c['id'] as int,
                              child: Text(c['name'] as String)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDialog(() => customerId = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: type,
                      decoration: const InputDecoration(labelText: 'Entry type'),
                      items: const [
                        DropdownMenuItem(
                          value: 'credit',
                          child: Text('Credit given'),
                        ),
                        DropdownMenuItem(
                          value: 'payment',
                          child: Text('Payment received'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) setDialog(() => type = value);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                        controller: amount,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                            labelText: 'Amount (₹)', prefixText: '₹ ')),
                    const SizedBox(height: 12),
                    TextField(
                        controller: note,
                        decoration: const InputDecoration(
                            labelText: 'Note (optional)')),
                  ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Save entry')),
                  ],
                )));
    final parsed = double.tryParse(amount.text.trim());
    if (ok == true && parsed != null && parsed > 0 && parsed.isFinite) {
      final paise = (parsed * 100).round();
      await MerchantRepository.instance.addLedgerEntry(
        customerId: customerId,
        type: type,
        amountPaise: paise,
        note: note.text.trim(),
      );
      await _load();
      await widget.onChanged();
    } else if (ok == true) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Enter a valid amount greater than zero.')));
    }
    amount.dispose();
    note.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: _entries.isEmpty
            ? const Center(child: Text('No khata entries yet.'))
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: _entries.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (context, index) {
                  final e = _entries[index];
                  final credit = e['type'] == 'credit';
                  final amount = (e['amount_paise'] as int) / 100;
                  final date = DateTime.tryParse(e['created_at'] as String);
                  return Card(
                      child: ListTile(
                    leading: CircleAvatar(
                        backgroundColor: credit
                            ? const Color(0xFFFFE8E5)
                            : const Color(0xFFE4F3EA),
                        child: Icon(
                            credit ? Icons.arrow_upward : Icons.arrow_downward,
                            color: credit
                                ? Colors.red.shade700
                                : Colors.green.shade700)),
                    title: Text(e['customer_name'] as String,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(
                        '${credit ? 'Credit given' : 'Payment received'} • ${date == null ? '' : DateFormat('dd MMM, hh:mm a').format(date)}${(e['note'] as String).isEmpty ? '' : '\n${e['note']}'}'),
                    isThreeLine: (e['note'] as String).isNotEmpty,
                    trailing: Text(
                        '${credit ? '+' : '−'}${_money.format(amount)}',
                        style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: credit
                                ? Colors.red.shade700
                                : Colors.green.shade700)),
                  ));
                },
              ),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: _addEntry,
            icon: const Icon(Icons.add),
            label: const Text('New entry')),
      );
}
