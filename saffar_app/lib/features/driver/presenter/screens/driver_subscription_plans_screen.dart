import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:saffar_app/core/palette.dart';
import 'package:saffar_app/core/service_locator.dart';
import 'package:saffar_app/features/driver/data/repositories/driver_repo.dart';
import 'package:saffar_app/features/driver/presenter/cubits/driver_cubit.dart';
import 'driver_subscription_status_screen.dart';

class DriverSubscriptionPlansScreen extends StatefulWidget {
  static const String routeName = '/driver_subscription_plans';

  const DriverSubscriptionPlansScreen({Key? key}) : super(key: key);

  @override
  State<DriverSubscriptionPlansScreen> createState() => _DriverSubscriptionPlansScreenState();
}

class _DriverSubscriptionPlansScreenState extends State<DriverSubscriptionPlansScreen> {
  final DriverRepo _driverRepo = sl<DriverRepo>();
  late Razorpay _razorpay;

  bool _isLoading = true;
  bool _isProcessingPayment = false;
  String? _error;
  List<Map<String, dynamic>> _plans = [];
  String? _selectedPlanId;
  Map<String, dynamic>? _pendingOrder;

  @override
  void initState() {
    super.initState();
    _initRazorpay();
    _fetchPlans();
  }

  void _initRazorpay() {
    _razorpay = Razorpay();
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _handlePaymentSuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _handlePaymentError);
    _razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, _handleExternalWallet);
  }

  @override
  void dispose() {
    _razorpay.clear();
    super.dispose();
  }

  Future<void> _fetchPlans() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final plans = await _driverRepo.getSubscriptionPlans();
      setState(() {
        _plans = plans;
        if (plans.isNotEmpty) {
          // Select monthly or first plan by default
          _selectedPlanId = plans.first['id']?.toString();
        }
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to load subscription plans: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _initiateCheckout() async {
    if (_selectedPlanId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a subscription plan.')),
      );
      return;
    }

    final token = context.read<DriverCubit>().state.token;
    final driver = context.read<DriverCubit>().state.currentDriver;
    if (token == null || driver == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Session expired. Please re-login.')),
      );
      return;
    }

    setState(() => _isProcessingPayment = true);

    try {
      final orderData = await _driverRepo.createSubscriptionOrder(token, _selectedPlanId!);
      _pendingOrder = orderData;

      final keyId = orderData['key_id']?.toString() ?? 'rzp_test_placeholder';
      final dynamic rawAmount = orderData['amount_minor'] ?? orderData['amount'];
      final int amount = (rawAmount is num) ? rawAmount.toInt() : (int.tryParse(rawAmount?.toString() ?? '0') ?? 0);
      final orderId = orderData['order_id']?.toString() ?? orderData['id']?.toString();
      final planName = orderData['plan_name']?.toString() ?? orderData['plan']?['name']?.toString() ?? 'Driver Plan';

      final options = {
        'key': keyId,
        'amount': amount,
        'name': 'Saffar Driver Partner',
        'order_id': orderId,
        'description': '$planName - Zero Commission Taxi Platform',
        'timeout': 300,
        'prefill': {
          'contact': driver.phone,
          'email': driver.email ?? 'driver@saffar.in',
          'name': driver.name,
        },
        'theme': {
          'color': '#F2994A',
        },
      };

      _razorpay.open(options);
    } catch (e) {
      setState(() => _isProcessingPayment = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to initialize payment: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _handlePaymentSuccess(PaymentSuccessResponse response) async {
    final token = context.read<DriverCubit>().state.token;
    if (token == null) return;

    try {
      final verifyRes = await _driverRepo.verifySubscriptionPayment(
        token,
        razorpayOrderId: response.orderId ?? _pendingOrder?['order_id']?.toString() ?? _pendingOrder?['id']?.toString() ?? '',
        razorpayPaymentId: response.paymentId ?? '',
        razorpaySignature: response.signature ?? '',
        planId: _selectedPlanId!,
      );

      // Refresh driver profile to sync subscription status
      await context.read<DriverCubit>().refreshProfile();

      if (mounted) {
        setState(() => _isProcessingPayment = false);
        Navigator.pushReplacementNamed(context, DriverSubscriptionStatusScreen.routeName);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(verifyRes['message'] ?? 'Payment successful! Application submitted for admin approval.'),
            backgroundColor: const Color(0xFF16A34A),
            duration: const Duration(seconds: 5),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isProcessingPayment = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Payment verification failed: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _handlePaymentError(PaymentFailureResponse response) {
    setState(() => _isProcessingPayment = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Payment cancelled or failed: ${response.message ?? "Unknown error"}'),
        backgroundColor: Colors.red.shade700,
      ),
    );
  }

  void _handleExternalWallet(ExternalWalletResponse response) {
    setState(() => _isProcessingPayment = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8F9FA),
      appBar: AppBar(
        title: const Text(
          'Driver Subscription Plans',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        backgroundColor: Colors.white,
        elevation: 0.5,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Palette.neutral),
          onPressed: () => Navigator.pop(context),
        ),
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
                        const Icon(Icons.error_outline_rounded, color: Colors.red, size: 48),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14)),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: _fetchPlans,
                          style: ElevatedButton.styleFrom(backgroundColor: Palette.primary),
                          child: const Text('Try Again', style: TextStyle(color: Colors.white)),
                        ),
                      ],
                    ),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header Value Proposition Banner
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: const Color(0xFF16A34A).withOpacity(0.2),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                '100% TAKE-HOME GUARANTEE',
                                style: TextStyle(
                                  color: Color(0xFF4ADE80),
                                  fontWeight: FontWeight.w900,
                                  fontSize: 11,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Zero Commission on Every Ride',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Keep 100% of customer trip fares in your pocket. Pay only a simple fixed subscription to run your taxi business on Saffar.',
                              style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),

                      const Text(
                        'Choose Your Plan',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                      ),
                      const SizedBox(height: 14),

                      // Subscription Plans List
                      ..._plans.map((plan) {
                        final planId = plan['id']?.toString() ?? '';
                        final isSelected = _selectedPlanId == planId;
                        final name = plan['name']?.toString() ?? 'Plan';
                        final dynamic rawAmount = plan['price_inr'] ?? plan['price'] ?? (plan['price_minor'] != null ? (plan['price_minor'] as num) / 100.0 : null);
                        final double amount = (rawAmount is num)
                            ? rawAmount.toDouble()
                            : (double.tryParse(rawAmount?.toString() ?? '0') ?? 0.0);
                        final durationDays = (plan['duration_days'] as num?)?.toInt() ?? 30;
                        final description = plan['description']?.toString() ?? '';
                        final perDay = (amount / (durationDays > 0 ? durationDays : 30)).toStringAsFixed(1);

                        return GestureDetector(
                          onTap: () => setState(() => _selectedPlanId = planId),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 16),
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: isSelected ? Palette.primary : const Color(0xFFE2E8F0),
                                width: isSelected ? 2.5 : 1.2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: isSelected
                                      ? Palette.primary.withOpacity(0.12)
                                      : Colors.black.withOpacity(0.04),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                                          color: isSelected ? Palette.primary : Colors.grey.shade400,
                                        ),
                                        const SizedBox(width: 12),
                                        Text(
                                          name,
                                          style: const TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                      ],
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF1F5F9),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        '$durationDays Days',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF475569),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Text(
                                      '₹${amount.toStringAsFixed(0)}',
                                      style: TextStyle(
                                        fontSize: 28,
                                        fontWeight: FontWeight.w900,
                                        color: isSelected ? Palette.primary : const Color(0xFF0F172A),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '≈ ₹$perDay / day',
                                      style: TextStyle(fontSize: 12, color: Colors.grey.shade600, fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                                if (description.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    description,
                                    style: TextStyle(fontSize: 13, color: Colors.grey.shade700, height: 1.3),
                                  ),
                                ],
                                const SizedBox(height: 12),
                                const Divider(height: 1, color: Color(0xFFF1F5F9)),
                                const SizedBox(height: 10),
                                const Row(
                                  children: [
                                    Icon(Icons.check_circle_rounded, size: 16, color: Color(0xFF16A34A)),
                                    SizedBox(width: 6),
                                    Text('0% Commission Deductions', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                    Spacer(),
                                    Icon(Icons.check_circle_rounded, size: 16, color: Color(0xFF16A34A)),
                                    SizedBox(width: 6),
                                    Text('Unlimited Trips', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),

                      const SizedBox(height: 12),

                      // Features Bullet List
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Column(
                          children: [
                            _FeatureItem('Stacking Validity: Renew early without losing any active days.'),
                            SizedBox(height: 8),
                            _FeatureItem('Super Admin approval ensures verified and quality fleet network.'),
                            SizedBox(height: 8),
                            _FeatureItem('Instant activation upon admin review with full ride dispatch access.'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 28),

                      // Pay & Subscribe CTA
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: ElevatedButton(
                          onPressed: _isProcessingPayment ? null : _initiateCheckout,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Palette.primary,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            elevation: 2,
                          ),
                          child: _isProcessingPayment
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                                )
                              : const Text(
                                  'Proceed to Razorpay Payment',
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
                                ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Center(
                        child: Text(
                          'Secured via Razorpay 256-bit encrypted checkout',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }
}

class _FeatureItem extends StatelessWidget {
  final String text;
  const _FeatureItem(this.text);

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.shield_outlined, size: 16, color: Color(0xFF475569)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 12, color: Color(0xFF475569), fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
