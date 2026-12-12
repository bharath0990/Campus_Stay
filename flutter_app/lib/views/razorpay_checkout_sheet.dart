import 'dart:async';
import 'package:flutter/material.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../services/services.dart';

enum _CheckoutStep {
  ready,
  creatingOrder,
  awaitingGateway,
  verifying,
  succeeded,
  failed,
}

class GatewayCheckoutOutcome {
  final bool succeeded;
  final String? paymentId;
  final String? orderId;
  final String? signature;
  final String? errorMessage;

  const GatewayCheckoutOutcome.success({
    required this.paymentId,
    required this.orderId,
    required this.signature,
  })  : succeeded = true,
        errorMessage = null;

  const GatewayCheckoutOutcome.failure(this.errorMessage)
      : succeeded = false,
        paymentId = null,
        orderId = null,
        signature = null;
}

typedef RazorpayGatewayRunner = Future<GatewayCheckoutOutcome> Function(
  Map<String, dynamic> options,
);

class RazorpayCheckoutSheet extends StatefulWidget {
  final int amount;
  final String bookingId;
  final String studentId;
  final String? invoiceId;
  final String? userEmail;
  final String? userPhone;
  final PaymentService paymentService;
  final Function(String transactionId) onPaymentSuccess;
  final RazorpayGatewayRunner? gatewayRunner;

  const RazorpayCheckoutSheet({
    super.key,
    required this.amount,
    required this.bookingId,
    required this.studentId,
    this.invoiceId,
    this.userEmail,
    this.userPhone,
    required this.paymentService,
    required this.onPaymentSuccess,
    this.gatewayRunner,
  });

  @override
  State<RazorpayCheckoutSheet> createState() => _RazorpayCheckoutSheetState();
}

class _RazorpayCheckoutSheetState extends State<RazorpayCheckoutSheet> {
  _CheckoutStep _step = _CheckoutStep.ready;
  String _statusMessage =
      'Authoritative payable balance is locked server-side before opening Razorpay Checkout.';
  int? _authoritativeAmountRupees;
  String? _verifiedPaymentId;

  bool get _isBusy =>
      _step == _CheckoutStep.creatingOrder ||
      _step == _CheckoutStep.awaitingGateway ||
      _step == _CheckoutStep.verifying;

  Future<GatewayCheckoutOutcome> _runNativeRazorpay(
    Map<String, dynamic> options,
  ) async {
    final razorpay = Razorpay();
    final completer = Completer<GatewayCheckoutOutcome>();

    void completeOnce(GatewayCheckoutOutcome outcome) {
      if (!completer.isCompleted) {
        completer.complete(outcome);
      }
      razorpay.clear();
    }

    razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse res) {
      final pid = res.paymentId?.trim() ?? '';
      final sig = res.signature?.trim() ?? '';
      if (pid.isEmpty || sig.isEmpty) {
        completeOnce(
          const GatewayCheckoutOutcome.failure(
            'Incomplete Razorpay confirmation received. Payment not verified.',
          ),
        );
        return;
      }
      completeOnce(
        GatewayCheckoutOutcome.success(
          paymentId: pid,
          orderId: res.orderId?.trim(),
          signature: sig,
        ),
      );
    });

    razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse res) {
      final msg = res.message?.trim();
      completeOnce(
        GatewayCheckoutOutcome.failure(
          (msg != null && msg.isNotEmpty)
              ? msg
              : 'Payment cancelled or declined by Razorpay.',
        ),
      );
    });

    razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, (ExternalWalletResponse res) {
      completeOnce(
        GatewayCheckoutOutcome.failure(
          'External wallet (${res.walletName ?? 'wallet'}) selected. Waiting for provider confirmation.',
        ),
      );
    });

    try {
      razorpay.open(options);
    } catch (e) {
      completeOnce(
        GatewayCheckoutOutcome.failure('Could not launch Razorpay SDK: $e'),
      );
    }

    return completer.future;
  }

  Future<void> _startSecureCheckout() async {
    if (_isBusy) return;

    setState(() {
      _step = _CheckoutStep.creatingOrder;
      _statusMessage = 'Reserving invoice balance with CampusStay server...';
    });

    // Authoritative payable amount is computed by the Edge Function from PostgreSQL.
    final order = await widget.paymentService.createRazorpayOrder(
      bookingId: widget.bookingId,
      invoiceId: widget.invoiceId,
    );

    final orderId = order?['orderId']?.toString().trim() ?? '';
    final attemptId = order?['attemptId']?.toString().trim() ?? '';
    final reservationToken = order?['reservationToken']?.toString().trim() ?? '';
    final resolvedInvoiceId =
        (order?['invoiceId'] ?? widget.invoiceId ?? '').toString().trim();
    final keyId = order?['keyId']?.toString().trim() ?? '';
    final currency = (order?['currency']?.toString().trim().isNotEmpty == true)
        ? order!['currency'].toString().trim()
        : 'INR';
    final amountPaise = order?['amountPaise'] is int
        ? order!['amountPaise'] as int
        : int.tryParse(order?['amountPaise']?.toString() ?? '') ?? 0;

    if (order == null ||
        orderId.isEmpty ||
        attemptId.isEmpty ||
        reservationToken.isEmpty ||
        resolvedInvoiceId.isEmpty ||
        keyId.isEmpty ||
        amountPaise <= 0) {
      if (!mounted) return;
      setState(() {
        _step = _CheckoutStep.failed;
        _statusMessage =
            'Unable to create a verified Razorpay order reservation. Please check your connection or retry.';
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _authoritativeAmountRupees = (amountPaise / 100).round();
      _step = _CheckoutStep.awaitingGateway;
      _statusMessage = 'Completing checkout via Razorpay...';
    });

    final options = <String, dynamic>{
      'key': keyId,
      'order_id': orderId,
      'amount': amountPaise,
      'currency': currency,
      'name': 'CampusStay',
      'description': 'Verified Rent & Booking Payment',
      'notes': {
        'attempt_id': attemptId,
        'booking_id': widget.bookingId,
        'invoice_id': resolvedInvoiceId,
        'student_id': widget.studentId,
      },
      if ((widget.userEmail ?? '').isNotEmpty || (widget.userPhone ?? '').isNotEmpty)
        'prefill': {
          if ((widget.userEmail ?? '').isNotEmpty) 'email': widget.userEmail,
          if ((widget.userPhone ?? '').isNotEmpty) 'contact': widget.userPhone,
        },
    };

    final runner = widget.gatewayRunner ?? _runNativeRazorpay;
    final gatewayOutcome = await runner(options);
    if (!mounted) return;

    if (!gatewayOutcome.succeeded ||
        (gatewayOutcome.paymentId ?? '').isEmpty ||
        (gatewayOutcome.signature ?? '').isEmpty) {
      setState(() {
        _step = _CheckoutStep.failed;
        _statusMessage =
            gatewayOutcome.errorMessage ?? 'Razorpay checkout was not completed.';
      });
      return;
    }

    setState(() {
      _step = _CheckoutStep.verifying;
      _statusMessage = 'Verifying cryptographic payment signature on server...';
    });

    final verified = await widget.paymentService.verifyPaymentSignature(
      bookingId: widget.bookingId,
      invoiceId: resolvedInvoiceId,
      attemptId: attemptId,
      reservationToken: reservationToken,
      razorpayOrderId: gatewayOutcome.orderId?.isNotEmpty == true
          ? gatewayOutcome.orderId!
          : orderId,
      razorpayPaymentId: gatewayOutcome.paymentId!,
      razorpaySignature: gatewayOutcome.signature!,
    );

    if (!mounted) return;

    if (!verified) {
      setState(() {
        _step = _CheckoutStep.failed;
        _statusMessage =
            'Server signature verification failed. Payment was not certified.';
      });
      return;
    }

    setState(() {
      _verifiedPaymentId = gatewayOutcome.paymentId!;
      _step = _CheckoutStep.succeeded;
      _statusMessage = 'Payment verified and recorded.';
    });

    Navigator.pop(context);
    widget.onPaymentSuccess(_verifiedPaymentId!);
  }

  @override
  Widget build(BuildContext context) {
    final displayRupees = _authoritativeAmountRupees ?? widget.amount;

    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF0B1E36),
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeader(displayRupees),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: _step == _CheckoutStep.failed
                          ? Colors.red.withValues(alpha: 0.16)
                          : Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _step == _CheckoutStep.failed
                            ? Colors.redAccent
                            : Colors.white24,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_isBusy)
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        else
                          Icon(
                            _step == _CheckoutStep.failed
                                ? Icons.error_outline
                                : _step == _CheckoutStep.succeeded
                                    ? Icons.check_circle_outline
                                    : Icons.verified_user_outlined,
                            color: _step == _CheckoutStep.failed
                                ? Colors.redAccent
                                : Colors.greenAccent,
                            size: 20,
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _statusMessage,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 48,
                    child: ElevatedButton.icon(
                      onPressed: _isBusy ? null : _startSecureCheckout,
                      icon: const Icon(Icons.lock_outline),
                      label: Text(
                        _step == _CheckoutStep.failed
                            ? 'Retry Razorpay Checkout'
                            : 'Pay ₹$displayRupees via Razorpay',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1976D2),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _isBusy ? null : () => Navigator.pop(context),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(int displayRupees) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: const BoxDecoration(
        color: Color(0xFF0F2647),
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.blue.shade800,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(Icons.bolt, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Razorpay Checkout',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  Text(
                    'CampusStay Verified Payment',
                    style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
                  ),
                ],
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '₹$displayRupees',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              Row(
                children: [
                  Icon(Icons.shield, size: 10, color: Colors.greenAccent.shade400),
                  const SizedBox(width: 2),
                  Text(
                    'SERVER VERIFIED',
                    style: TextStyle(
                      color: Colors.greenAccent.shade400,
                      fontSize: 8,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
