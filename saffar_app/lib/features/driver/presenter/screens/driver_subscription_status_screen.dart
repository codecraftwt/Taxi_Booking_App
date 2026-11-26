import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:saffar_app/core/palette.dart';
import 'package:saffar_app/core/service_locator.dart';
import 'package:saffar_app/features/driver/data/repositories/driver_repo.dart';
import 'package:saffar_app/features/driver/presenter/cubits/driver_cubit.dart';
import 'driver_subscription_plans_screen.dart';

class DriverSubscriptionStatusScreen extends StatefulWidget {
  static const String routeName = '/driver_subscription_status';

  const DriverSubscriptionStatusScreen({Key? key}) : super(key: key);

  @override
  State<DriverSubscriptionStatusScreen> createState() => _DriverSubscriptionStatusScreenState();
}

class _DriverSubscriptionStatusScreenState extends State<DriverSubscriptionStatusScreen> {
  final DriverRepo _driverRepo = sl<DriverRepo>();
  bool _isLoading = true;
  String? _error;
  Map<String, dynamic>? _statusData;

  @override
  void initState() {
    super.initState();
    _fetchStatus();
  }

  Future<void> _fetchStatus() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final token = context.read<DriverCubit>().state.token;
    if (token == null) {
      setState(() {
        _error = 'Driver authentication token missing.';
        _isLoading = false;
      });
      return;
    }

    try {
      final res = await _driverRepo.getSubscriptionStatus(token);
      await context.read<DriverCubit>().refreshProfile();
      setState(() {
        _statusData = res;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to load subscription status: $e';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final rawStatus = _statusData?['subscription_status'] ?? _statusData?['status'];
    final status = rawStatus?.toString().toLowerCase() ?? 'none';
    final activeSub = _statusData?['active_subscription'] as Map<String, dynamic>?
        ?? (status == 'active' ? (_statusData?['subscription'] as Map<String, dynamic>?) : null);
    final pendingSub = _statusData?['pending_subscription'] as Map<String, dynamic>?
        ?? (status == 'pending_approval' ? (_statusData?['subscription'] as Map<String, dynamic>?) : null);
    final history = (_statusData?['history'] as List<dynamic>?) ?? [];

    return Scaffold(
      backgroundColor: const Color(0xFFF8F9FA),
      appBar: AppBar(
        title: const Text(
          'My Subscription Status',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        backgroundColor: Colors.white,
        elevation: 0.5,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Palette.neutral),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Palette.neutral),
            onPressed: _fetchStatus,
            tooltip: 'Refresh Status',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: Palette.primary))
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.cloud_off_rounded, color: Colors.red, size: 48),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14)),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: _fetchStatus,
                          style: ElevatedButton.styleFrom(backgroundColor: Palette.primary),
                          child: const Text('Retry', style: TextStyle(color: Colors.white)),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _fetchStatus,
                  color: Palette.primary,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Status Card Banner
                        _buildStatusCard(status, activeSub, pendingSub),
                        const SizedBox(height: 24),

                        // Plan Details or Pending Review Notice
                        if (pendingSub != null) ...[
                          _buildPendingCard(pendingSub),
                          const SizedBox(height: 20),
                        ],

                        if (activeSub != null) ...[
                          _buildActiveDetailsCard(activeSub),
                          const SizedBox(height: 20),
                        ],

                        // Renewal Action
                        _buildActionButtons(status),
                        const SizedBox(height: 28),

                        // Subscription History
                        const Text(
                          'Payment & Subscription History',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                        ),
                        const SizedBox(height: 12),
                        _buildHistoryList(history),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
                ),
    );
  }

  Widget _buildStatusCard(String status, Map<String, dynamic>? activeSub, Map<String, dynamic>? pendingSub) {
    Color bgGradientStart;
    Color bgGradientEnd;
    Color badgeBg;
    Color badgeText;
    String badgeTitle;
    String mainTitle;
    String description;
    IconData icon;

    switch (status) {
      case 'active':
        bgGradientStart = const Color(0xFF065F46);
        bgGradientEnd = const Color(0xFF047857);
        badgeBg = const Color(0xFF10B981).withOpacity(0.25);
        badgeText = const Color(0xFFA7F3D0);
        badgeTitle = 'ACTIVE SUBSCRIPTION';
        mainTitle = 'Ready to Accept Rides';
        description = 'You are currently on a zero-commission active plan. 100% of trip fares are yours.';
        icon = Icons.verified_rounded;
        break;
      case 'pending_approval':
        bgGradientStart = const Color(0xFF4C1D95);
        bgGradientEnd = const Color(0xFF5B21B6);
        badgeBg = const Color(0xFF8B5CF6).withOpacity(0.25);
        badgeText = const Color(0xFFDDD6FE);
        badgeTitle = 'PAYMENT VERIFIED • AWAITING APPROVAL';
        mainTitle = 'Under Super Admin Review';
        description = 'We received your plan payment! Super Admin is verifying your subscription and KYC documents before unlocking live dispatch.';
        icon = Icons.hourglass_top_rounded;
        break;
      case 'expired':
        bgGradientStart = const Color(0xFF7F1D1D);
        bgGradientEnd = const Color(0xFF991B1B);
        badgeBg = const Color(0xFFEF4444).withOpacity(0.25);
        badgeText = const Color(0xFFFECACA);
        badgeTitle = 'SUBSCRIPTION EXPIRED';
        mainTitle = 'Renewal Required to Go Online';
        description = 'Your previous plan has ended. Renew now to continue accepting passenger bookings.';
        icon = Icons.timer_off_rounded;
        break;
      case 'rejected':
        bgGradientStart = const Color(0xFF374151);
        bgGradientEnd = const Color(0xFF1F2937);
        badgeBg = const Color(0xFFEF4444).withOpacity(0.25);
        badgeText = const Color(0xFFFECACA);
        badgeTitle = 'APPLICATION REJECTED';
        mainTitle = 'Verification Rejected';
        description = 'Your subscription application was rejected. Please contact support or select a new plan.';
        icon = Icons.cancel_rounded;
        break;
      default:
        bgGradientStart = const Color(0xFF1E293B);
        bgGradientEnd = const Color(0xFF0F172A);
        badgeBg = const Color(0xFFF59E0B).withOpacity(0.25);
        badgeText = const Color(0xFFFDE68A);
        badgeTitle = 'NO ACTIVE PLAN';
        mainTitle = 'Choose a Subscription Plan';
        description = 'Subscribe to Saffar to go online, accept rides, and keep 100% of your earnings with zero commission.';
        icon = Icons.card_membership_rounded;
        break;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [bgGradientStart, bgGradientEnd],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: bgGradientEnd.withOpacity(0.3),
            blurRadius: 15,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badgeTitle,
                  style: TextStyle(
                    color: badgeText,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              Icon(icon, color: Colors.white70, size: 28),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            mainTitle,
            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingCard(Map<String, dynamic> pending) {
    final planName = pending['plan_name']?.toString() ?? 'Plan';
    final amount = (pending['amount_paid'] as num?)?.toDouble()
        ?? (pending['price_inr'] as num?)?.toDouble()
        ?? ((pending['price_minor'] as num?) != null ? (pending['price_minor'] as num) / 100.0 : 0.0);
    final paymentId = pending['razorpay_payment_id']?.toString()
        ?? pending['payment_id']?.toString()
        ?? pending['razorpay_order_id']?.toString()
        ?? 'Captured';

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F3FF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFC4B5FD)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.pending_actions_rounded, color: Color(0xFF7C3AED), size: 20),
              SizedBox(width: 8),
              Text(
                'Pending Super Admin Approval',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: Color(0xFF5B21B6)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _infoRow('Selected Plan', planName),
          const SizedBox(height: 6),
          _infoRow('Amount Paid', '₹${amount.toStringAsFixed(2)}'),
          const SizedBox(height: 6),
          _infoRow('Payment Reference', paymentId.length > 18 ? '${paymentId.substring(0, 18)}...' : paymentId),
        ],
      ),
    );
  }

  Widget _buildActiveDetailsCard(Map<String, dynamic> active) {
    final planName = active['plan_name']?.toString() ?? 'Active Plan';
    final endDateStr = active['end_date']?.toString() ?? '';
    final daysRemaining = active['days_remaining'] ?? 0;
    final amount = (active['amount_paid'] as num?)?.toDouble()
        ?? (active['price_inr'] as num?)?.toDouble()
        ?? ((active['price_minor'] as num?) != null ? (active['price_minor'] as num) / 100.0 : 0.0);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                planName,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: Color(0xFF0F172A)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFDCFCE7),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$daysRemaining Days Left',
                  style: const TextStyle(color: Color(0xFF15803D), fontWeight: FontWeight.w800, fontSize: 12),
                ),
              ),
            ],
          ),
          const Divider(height: 20, color: Color(0xFFF1F5F9)),
          _infoRow('Valid Until', _formatDate(endDateStr)),
          const SizedBox(height: 8),
          _infoRow('Subscription Fee', '₹${amount.toStringAsFixed(2)}'),
          const SizedBox(height: 8),
          _infoRow('Platform Commission', '0% (Keep 100% of Fares)', highlight: true),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value, {bool highlight = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: Color(0xFF64748B), fontSize: 13, fontWeight: FontWeight.w600)),
        Text(
          value,
          style: TextStyle(
            color: highlight ? const Color(0xFF16A34A) : const Color(0xFF0F172A),
            fontSize: 13,
            fontWeight: highlight ? FontWeight.w800 : FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _buildActionButtons(String status) {
    final canRenewOrBuy = status != 'pending_approval';

    if (!canRenewOrBuy) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(12),
        ),
        alignment: Alignment.center,
        child: const Text(
          '⏳ Your subscription is awaiting admin approval. Please check back shortly.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
        ),
      );
    }

    final buttonLabel = status == 'active' ? 'Renew / Extend Subscription' : 'Browse & Purchase Subscription Plan';

    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton.icon(
        onPressed: () {
          Navigator.pushNamed(context, DriverSubscriptionPlansScreen.routeName).then((_) => _fetchStatus());
        },
        icon: const Icon(Icons.stars_rounded, color: Colors.white, size: 20),
        label: Text(
          buttonLabel,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: Palette.primary,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          elevation: 1,
        ),
      ),
    );
  }

  Widget _buildHistoryList(List<dynamic> history) {
    if (history.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        alignment: Alignment.center,
        child: const Text(
          'No prior subscription transactions found.',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: history.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (ctx, index) {
        final item = Map<String, dynamic>.from(history[index] as Map);
        final planName = item['plan_name']?.toString() ?? 'Plan';
        final status = item['status']?.toString() ?? 'completed';
        final amount = (item['amount_paid'] as num?)?.toDouble()
            ?? (item['price_inr'] as num?)?.toDouble()
            ?? ((item['price_minor'] as num?) != null ? (item['price_minor'] as num) / 100.0 : 0.0);
        final date = _formatDate(item['created_at'] ?? item['start_date']);

        Color statusColor;
        if (status == 'active' || status == 'completed') {
          statusColor = const Color(0xFF16A34A);
        } else if (status == 'pending_approval') {
          statusColor = const Color(0xFF7C3AED);
        } else {
          statusColor = Colors.grey;
        }

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFF1F5F9)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(planName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                  const SizedBox(height: 3),
                  Text(date, style: TextStyle(color: Colors.grey.shade500, fontSize: 11)),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('₹${amount.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(
                    status.toUpperCase().replaceAll('_', ' '),
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: statusColor),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  String _formatDate(dynamic date) {
    if (date == null) return '—';
    try {
      final dt = DateTime.parse(date.toString()).toLocal();
      final months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
    } catch (_) {
      return date.toString();
    }
  }
}
