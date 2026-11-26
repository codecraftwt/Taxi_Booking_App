import 'package:flutter/material.dart';
import '../../core/admin_theme.dart';
import '../../core/admin_api_service.dart';

class AdminSubscriptionsScreen extends StatefulWidget {
  const AdminSubscriptionsScreen({Key? key}) : super(key: key);

  @override
  State<AdminSubscriptionsScreen> createState() => _AdminSubscriptionsScreenState();
}

class _AdminSubscriptionsScreenState extends State<AdminSubscriptionsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  String? _errorMessage;

  // Data
  Map<String, dynamic> _revenueData = {};
  List<dynamic> _pendingList = [];
  List<dynamic> _activeList = [];
  List<dynamic> _expiredList = [];
  List<dynamic> _allList = [];
  List<dynamic> _plansList = [];

  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _loadAllData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAllData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final revenueFuture = AdminApiService.instance.getSubscriptionRevenue();
      final pendingFuture = AdminApiService.instance.getPendingSubscriptions();
      final allSubsFuture = AdminApiService.instance.getSubscriptions(status: 'all', search: _searchQuery);
      final activeSubsFuture = AdminApiService.instance.getSubscriptions(status: 'active');
      final expiredSubsFuture = AdminApiService.instance.getSubscriptions(status: 'expired');
      final plansFuture = AdminApiService.instance.getSubscriptionPlans();

      final results = await Future.wait([
        revenueFuture,
        pendingFuture,
        allSubsFuture,
        activeSubsFuture,
        expiredSubsFuture,
        plansFuture,
      ]);

      if (mounted) {
        setState(() {
          _revenueData = results[0] as Map<String, dynamic>;
          _pendingList = results[1] as List<dynamic>;
          _allList = (results[2] as Map<String, dynamic>)['subscriptions'] ?? [];
          _activeList = (results[3] as Map<String, dynamic>)['subscriptions'] ?? [];
          _expiredList = (results[4] as Map<String, dynamic>)['subscriptions'] ?? [];
          _plansList = results[5] as List<dynamic>;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _handleApprove(String subscriptionId, String driverName) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Approve Driver Subscription'),
        content: Text('Are you sure you want to approve the subscription for $driverName?\n\n'
            'This will activate the driver account and set their validity period based on the paid plan.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.successGreen),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Approve & Activate'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      final success = await AdminApiService.instance.approveSubscription(subscriptionId);
      if (success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Subscription approved for $driverName! Driver account is now active.'),
            backgroundColor: AdminTheme.successGreen,
          ),
        );
        _loadAllData();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Approval failed: $e'), backgroundColor: AdminTheme.errorRed),
        );
      }
    }
  }

  Future<void> _handleReject(String subscriptionId, String driverName) async {
    final reasonController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reject Subscription Application'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Provide a reason for rejecting $driverName\'s subscription application:'),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              decoration: const InputDecoration(
                hintText: 'e.g. Incomplete KYC documents or payment discrepancy',
                border: OutlineInputBorder(),
              ),
              maxLines: 3,
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.errorRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reject Application'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      final success = await AdminApiService.instance.rejectSubscription(
        subscriptionId,
        reasonController.text.trim().isEmpty ? 'Document or verification issue.' : reasonController.text.trim(),
      );
      if (success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Subscription rejected for $driverName.'), backgroundColor: AdminTheme.warning),
        );
        _loadAllData();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Rejection failed: $e'), backgroundColor: AdminTheme.errorRed),
        );
      }
    }
  }

  void _showPlanDialog({Map<String, dynamic>? plan}) {
    final isEdit = plan != null;
    final nameCtrl = TextEditingController(text: plan?['name']?.toString() ?? '');
    final durationCtrl = TextEditingController(text: plan?['duration_days']?.toString() ?? '30');
    final priceCtrl = TextEditingController(text: (plan?['price_inr'] ?? '').toString());
    final descCtrl = TextEditingController(text: plan?['description']?.toString() ?? '');
    final featuresCtrl = TextEditingController(
      text: (plan?['features'] is List) ? (plan!['features'] as List).join('\n') : '',
    );
    bool isActive = plan?['is_active'] ?? true;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(isEdit ? 'Edit Subscription Plan' : 'Create New Subscription Plan'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 500,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Plan Name (e.g. Monthly Pro)', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: durationCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Duration (Days)', border: OutlineInputBorder()),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: priceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Price (₹ INR)', border: OutlineInputBorder()),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Description', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: featuresCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Features / Benefits (One per line)',
                      hintText: '0% per-ride commission\nUnlimited rides\n24/7 priority dispatch',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    title: const Text('Plan Active (Available to drivers)'),
                    value: isActive,
                    onChanged: (val) => setDialogState(() => isActive = val),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.primaryOrange),
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final duration = int.tryParse(durationCtrl.text.trim()) ?? 0;
                final price = double.tryParse(priceCtrl.text.trim()) ?? 0.0;
                final desc = descCtrl.text.trim();
                final features = featuresCtrl.text
                    .split('\n')
                    .map((f) => f.trim())
                    .where((f) => f.isNotEmpty)
                    .toList();

                if (name.isEmpty || duration <= 0 || price <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Please enter valid name, duration, and price.')),
                  );
                  return;
                }

                Navigator.pop(ctx);
                try {
                  if (isEdit) {
                    await AdminApiService.instance.updateSubscriptionPlan(plan!['id'], {
                      'name': name,
                      'duration_days': duration,
                      'price_inr': price,
                      'description': desc,
                      'features': features,
                      'is_active': isActive,
                    });
                  } else {
                    await AdminApiService.instance.createSubscriptionPlan({
                      'name': name,
                      'duration_days': duration,
                      'price_inr': price,
                      'description': desc,
                      'features': features,
                    });
                  }
                  _loadAllData();
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Plan operation failed: $e'), backgroundColor: AdminTheme.errorRed),
                    );
                  }
                }
              },
              child: Text(isEdit ? 'Save Changes' : 'Create Plan'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AdminTheme.background,
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Bar
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Driver Subscription Management', style: AdminTheme.headingLarge),
                    const SizedBox(height: 4),
                    Text(
                      '100% Subscription Model: 0% per-ride platform commission. Manage plans, approvals, and revenue.',
                      style: AdminTheme.bodySecondary,
                    ),
                  ],
                ),
                Row(
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Refresh'),
                      onPressed: _loadAllData,
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.primaryOrange),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Create Plan'),
                      onPressed: () => _showPlanDialog(),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Tabs
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AdminTheme.border),
              ),
              child: TabBar(
                controller: _tabController,
                labelColor: AdminTheme.primaryOrange,
                unselectedLabelColor: AdminTheme.textSecondary,
                indicatorColor: AdminTheme.primaryOrange,
                tabs: [
                  Tab(
                    icon: const Icon(Icons.analytics_rounded, size: 18),
                    text: 'Overview & Revenue',
                  ),
                  Tab(
                    icon: Badge(
                      isLabelVisible: _pendingList.isNotEmpty,
                      label: Text('${_pendingList.length}'),
                      child: const Icon(Icons.pending_actions_rounded, size: 18),
                    ),
                    text: 'Pending Approvals (${_pendingList.length})',
                  ),
                  Tab(
                    icon: const Icon(Icons.check_circle_rounded, size: 18),
                    text: 'Active (${_activeList.length})',
                  ),
                  Tab(
                    icon: const Icon(Icons.history_rounded, size: 18),
                    text: 'Expired / All (${_allList.length})',
                  ),
                  Tab(
                    icon: const Icon(Icons.card_membership_rounded, size: 18),
                    text: 'Plans (${_plansList.length})',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Tab Content
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: AdminTheme.primaryOrange))
                  : _errorMessage != null
                      ? Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.error_outline, size: 48, color: AdminTheme.errorRed),
                              const SizedBox(height: 12),
                              Text('Failed to load subscription data: $_errorMessage'),
                              const SizedBox(height: 12),
                              ElevatedButton(onPressed: _loadAllData, child: const Text('Retry')),
                            ],
                          ),
                        )
                      : TabBarView(
                          controller: _tabController,
                          children: [
                            _buildOverviewTab(),
                            _buildPendingTab(),
                            _buildActiveTab(),
                            _buildHistoryTab(),
                            _buildPlansTab(),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  // --- TAB 1: OVERVIEW & REVENUE ---
  Widget _buildOverviewTab() {
    final summary = _revenueData['revenue_summary'] ?? {};
    final planBreakdown = (_revenueData['plan_breakdown'] as List?) ?? [];
    final recentPayments = (_revenueData['recent_payments'] as List?) ?? [];

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Stat Cards
          Row(
            children: [
              _statCard('Total Revenue', '₹${summary['total_revenue'] ?? 0}', Icons.payments_rounded, AdminTheme.successGreen),
              const SizedBox(width: 16),
              _statCard('Today Revenue', '₹${summary['today_revenue'] ?? 0}', Icons.today_rounded, AdminTheme.primaryOrange),
              const SizedBox(width: 16),
              _statCard('Active Subscribers', '${summary['current_active_subscribers'] ?? 0}', Icons.drive_eta_rounded, AdminTheme.info),
              const SizedBox(width: 16),
              _statCard('Pending Approvals', '${summary['pending_approvals'] ?? 0}', Icons.pending_rounded, AdminTheme.warning),
            ],
          ),
          const SizedBox(height: 24),

          // Plan Breakdown & Recent Payments
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Left: Revenue by Plan
              Expanded(
                flex: 5,
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: AdminTheme.cardDecoration,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Subscription Revenue by Plan', style: AdminTheme.headingSmall),
                      const SizedBox(height: 16),
                      if (planBreakdown.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('No subscription sales recorded yet.', style: AdminTheme.bodySecondary),
                        )
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: planBreakdown.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (ctx, i) {
                            final p = planBreakdown[i];
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(p['plan_name'] ?? 'Plan', style: const TextStyle(fontWeight: FontWeight.bold)),
                                      Text('${p['duration_days']} Days • ${p['subscriptions_sold']} Subscribed',
                                          style: AdminTheme.bodySecondary),
                                    ],
                                  ),
                                  Text(
                                    '₹${p['revenue_generated'] ?? 0}',
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AdminTheme.successGreen),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 20),

              // Right: Recent Subscription Transactions
              Expanded(
                flex: 6,
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: AdminTheme.cardDecoration,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Recent Subscription Payments', style: AdminTheme.headingSmall),
                      const SizedBox(height: 16),
                      if (recentPayments.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('No recent payments.', style: AdminTheme.bodySecondary),
                        )
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: recentPayments.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (ctx, i) {
                            final tx = recentPayments[i];
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(tx['driver_name'] ?? 'Driver', style: const TextStyle(fontWeight: FontWeight.bold)),
                                      Text('${tx['plan_name']} • ID: ${tx['razorpay_payment_id'] ?? tx['subscription_id']}',
                                          style: AdminTheme.bodySecondary),
                                    ],
                                  ),
                                  Text(
                                    '+₹${tx['amount_inr'] ?? 0}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, color: AdminTheme.successGreen),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // --- TAB 2: PENDING APPROVALS ---
  Widget _buildPendingTab() {
    if (_pendingList.isEmpty) {
      return Center(
        child: Container(
          padding: const EdgeInsets.all(32),
          decoration: AdminTheme.cardDecoration,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Icons.check_circle_outline, size: 54, color: AdminTheme.successGreen),
              SizedBox(height: 12),
              Text('All Caught Up!', style: AdminTheme.headingSmall),
              SizedBox(height: 4),
              Text('No pending driver subscription applications awaiting approval.', style: AdminTheme.bodySecondary),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      itemCount: _pendingList.length,
      separatorBuilder: (_, __) => const SizedBox(height: 16),
      itemBuilder: (ctx, index) {
        final item = _pendingList[index];
        final driverName = item['driver_name'] ?? 'Driver';
        final phone = item['driver_phone'] ?? '';
        final vehicle = '${item['vehicle_category'] ?? 'Vehicle'} • ${item['vehicle_model'] ?? ''} (${item['registration_number'] ?? ''})';
        final planName = item['plan_name'] ?? '';
        final amountInr = item['price_inr'] ?? 0;
        final paymentId = item['razorpay_payment_id'] ?? item['razorpay_order_id'] ?? 'N/A';
        final kycStatus = (item['kyc_status'] ?? 'pending').toString().toUpperCase();
        final isKycApproved = kycStatus == 'APPROVED';

        return Container(
          padding: const EdgeInsets.all(20),
          decoration: AdminTheme.cardDecoration,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Avatar Icon
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AdminTheme.primaryOrange.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.person, color: AdminTheme.primaryOrange, size: 28),
              ),
              const SizedBox(width: 16),

              // Details
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(driverName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        const SizedBox(width: 8),
                        Text(phone, style: AdminTheme.bodySecondary),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: isKycApproved ? AdminTheme.successBg : AdminTheme.warningBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'KYC: $kycStatus',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: isKycApproved ? AdminTheme.successGreen : AdminTheme.warning,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('Vehicle: $vehicle', style: const TextStyle(fontSize: 13)),
                    const SizedBox(height: 4),
                    Text(
                      'Selected Plan: $planName (${item['duration_days']} Days) • ₹$amountInr • Razorpay Payment ID: $paymentId',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.blueGrey.shade800),
                    ),
                    const SizedBox(height: 4),
                    Text('Applied: ${item['created_at']?.toString().split('T')[0] ?? ''}', style: AdminTheme.bodySecondary),
                  ],
                ),
              ),

              // Action Buttons
              Column(
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.successGreen),
                    icon: const Icon(Icons.check, size: 16),
                    label: const Text('Approve & Activate'),
                    onPressed: () => _handleApprove(item['id'], driverName),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: AdminTheme.errorRed),
                    icon: const Icon(Icons.close, size: 16),
                    label: const Text('Reject'),
                    onPressed: () => _handleReject(item['id'], driverName),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  // --- TAB 3: ACTIVE SUBSCRIPTIONS ---
  Widget _buildActiveTab() {
    return _buildSubscriptionList(_activeList, emptyMessage: 'No active driver subscriptions.');
  }

  // --- TAB 4: ALL / EXPIRED SUBSCRIPTIONS ---
  Widget _buildHistoryTab() {
    return _buildSubscriptionList(_allList, emptyMessage: 'No subscriptions found.');
  }

  Widget _buildSubscriptionList(List<dynamic> list, {required String emptyMessage}) {
    if (list.isEmpty) {
      return Center(
        child: Container(
          padding: const EdgeInsets.all(32),
          decoration: AdminTheme.cardDecoration,
          child: Text(emptyMessage, style: AdminTheme.bodySecondary),
        ),
      );
    }

    return ListView.separated(
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (ctx, i) {
        final s = list[i];
        final status = (s['status'] ?? '').toString();
        final isActive = status == 'active';
        final isPending = status == 'pending_approval';

        Color badgeColor = AdminTheme.textSecondary;
        Color badgeBg = Colors.grey.shade100;
        if (isActive) {
          badgeColor = AdminTheme.successGreen;
          badgeBg = AdminTheme.successBg;
        } else if (isPending) {
          badgeColor = AdminTheme.warning;
          badgeBg = AdminTheme.warningBg;
        } else if (status == 'rejected' || status == 'expired') {
          badgeColor = AdminTheme.errorRed;
          badgeBg = AdminTheme.errorBg;
        }

        return Container(
          padding: const EdgeInsets.all(16),
          decoration: AdminTheme.cardDecoration,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(s['driver_name'] ?? 'Driver', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                        const SizedBox(width: 8),
                        Text(s['driver_phone'] ?? '', style: AdminTheme.bodySecondary),
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(4)),
                          child: Text(status.toUpperCase(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: badgeColor)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Plan: ${s['plan_name']} • ₹${s['price_inr']} • Start: ${s['start_date']?.toString().split('T')[0] ?? 'N/A'} • Expiry: ${s['end_date']?.toString().split('T')[0] ?? 'N/A'}',
                      style: const TextStyle(fontSize: 13),
                    ),
                    if (s['razorpay_payment_id'] != null)
                      Text('Payment Ref: ${s['razorpay_payment_id']}', style: AdminTheme.bodySecondary),
                  ],
                ),
              ),
              if (isPending)
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.successGreen),
                  onPressed: () => _handleApprove(s['id'], s['driver_name'] ?? 'Driver'),
                  child: const Text('Approve'),
                ),
            ],
          ),
        );
      },
    );
  }

  // --- TAB 5: PLANS (CRUD) ---
  Widget _buildPlansTab() {
    return ListView.separated(
      itemCount: _plansList.length,
      separatorBuilder: (_, __) => const SizedBox(height: 16),
      itemBuilder: (ctx, i) {
        final p = _plansList[i];
        final isActive = p['is_active'] == true;
        final features = (p['features'] as List?) ?? [];

        return Container(
          padding: const EdgeInsets.all(20),
          decoration: AdminTheme.cardDecoration,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(p['name'] ?? 'Plan', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: isActive ? AdminTheme.successBg : AdminTheme.errorBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            isActive ? 'ACTIVE' : 'INACTIVE',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: isActive ? AdminTheme.successGreen : AdminTheme.errorRed,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '₹${p['price_inr'] ?? p['price'] ?? ((p['price_minor'] ?? 0) / 100.0)} • Duration: ${p['duration_days']} Days • Total Subscribers: ${p['total_subscribers'] ?? 0} (Active: ${p['active_subscribers'] ?? 0})',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.blueGrey.shade800),
                    ),
                    if (p['description'] != null && (p['description'] as String).isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(p['description'], style: AdminTheme.bodySecondary),
                    ],
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: features
                          .map((f) => Chip(
                                label: Text(f.toString(), style: const TextStyle(fontSize: 11)),
                                visualDensity: VisualDensity.compact,
                                backgroundColor: Colors.grey.shade100,
                              ))
                          .toList(),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.edit, size: 16),
                label: const Text('Edit Plan'),
                onPressed: () => _showPlanDialog(plan: p),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _statCard(String title, String value, IconData icon, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: AdminTheme.cardDecoration,
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: color.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: 24),
            ),
            const SizedBox(width: 16),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AdminTheme.bodySecondary),
                const SizedBox(height: 4),
                Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: AdminTheme.textPrimary)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
