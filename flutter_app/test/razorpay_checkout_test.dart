import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:campus_stay/main.dart';
import 'package:campus_stay/services/services.dart';
import 'package:campus_stay/views/razorpay_checkout_sheet.dart';

class _FakePaymentService implements PaymentService {
  final Map<String, dynamic>? orderResponse;
  final bool verifyResult;

  int createOrderCalls = 0;
  int verifyCalls = 0;
  Map<String, dynamic>? lastVerifyArgs;

  _FakePaymentService({
    this.orderResponse,
    this.verifyResult = true,
  });

  @override
  Future<Map<String, dynamic>?> createRazorpayOrder({
    required String bookingId,
    String? invoiceId,
    int? amount,
  }) async {
    createOrderCalls += 1;
    return orderResponse;
  }

  @override
  Future<bool> verifyPaymentSignature({
    required String bookingId,
    required String invoiceId,
    required String attemptId,
    required String reservationToken,
    required String razorpayOrderId,
    required String razorpayPaymentId,
    required String razorpaySignature,
    String method = 'Razorpay Gateway',
  }) async {
    verifyCalls += 1;
    lastVerifyArgs = {
      'bookingId': bookingId,
      'invoiceId': invoiceId,
      'attemptId': attemptId,
      'reservationToken': reservationToken,
      'razorpayOrderId': razorpayOrderId,
      'razorpayPaymentId': razorpayPaymentId,
      'razorpaySignature': razorpaySignature,
      'method': method,
    };
    return verifyResult;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapSheet(RazorpayCheckoutSheet sheet) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => ElevatedButton(
          onPressed: () {
            showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              builder: (_) => sheet,
            );
          },
          child: const Text('Open Checkout'),
        ),
      ),
    ),
  );
}

void main() {
  group('QA environment isolation guard', () {
    test('allows production build pointing to production Supabase project', () {
      expect(
        shouldAllowSupabaseInit(
          appEnv: 'production',
          supabaseUrl: 'https://qynghqgbitcbczvfervg.supabase.co',
          anonKey: 'test-anon-key',
        ),
        isTrue,
      );
    });

    test('blocks non-production builds from targeting production project', () {
      expect(
        shouldAllowSupabaseInit(
          appEnv: 'qa',
          supabaseUrl: 'https://qynghqgbitcbczvfervg.supabase.co',
          anonKey: 'test-anon-key',
        ),
        isFalse,
      );
      expect(
        shouldAllowSupabaseInit(
          appEnv: 'staging',
          supabaseUrl: 'https://QYNGHQGBITCBCZVFERVG.supabase.co',
          anonKey: 'test-anon-key',
        ),
        isFalse,
      );
    });

    test('allows non-production builds pointing to isolated staging URL', () {
      expect(
        shouldAllowSupabaseInit(
          appEnv: 'staging',
          supabaseUrl: 'https://staging-project-ref.supabase.co',
          anonKey: 'staging-anon-key',
        ),
        isTrue,
      );
    });

    test('blocks empty URL or empty anon key', () {
      expect(
        shouldAllowSupabaseInit(
          appEnv: 'production',
          supabaseUrl: '',
          anonKey: 'key',
        ),
        isFalse,
      );
      expect(
        shouldAllowSupabaseInit(
          appEnv: 'production',
          supabaseUrl: 'https://staging-project-ref.supabase.co',
          anonKey: '   ',
        ),
        isFalse,
      );
    });
  });

  group('RazorpayCheckoutSheet secure gateway & verification flow', () {
    testWidgets('creates server order, runs gateway, and verifies signature before success', (tester) async {
      final paymentService = _FakePaymentService(
        orderResponse: {
          'orderId': 'order_srv_001',
          'attemptId': 'attempt_001',
          'reservationToken': 'res_tok_001',
          'invoiceId': 'inv_001',
          'keyId': 'rzp_test_key',
          'amountPaise': 850000,
          'currency': 'INR',
        },
        verifyResult: true,
      );

      String? succeededTxId;
      Map<String, dynamic>? capturedGatewayOptions;

      await tester.pumpWidget(
        _wrapSheet(
          RazorpayCheckoutSheet(
            amount: 5000,
            bookingId: 'bkg_001',
            studentId: 'stu_001',
            paymentService: paymentService,
            onPaymentSuccess: (txId) => succeededTxId = txId,
            gatewayRunner: (options) async {
              capturedGatewayOptions = options;
              return const GatewayCheckoutOutcome.success(
                paymentId: 'pay_live_999',
                orderId: 'order_srv_001',
                signature: 'hmac_sig_valid',
              );
            },
          ),
        ),
      );

      await tester.tap(find.text('Open Checkout'));
      await tester.pumpAndSettle();

      expect(find.text('Pay ₹5000 via Razorpay'), findsOneWidget);
      await tester.tap(find.text('Pay ₹5000 via Razorpay'));
      await tester.pumpAndSettle();

      expect(paymentService.createOrderCalls, 1);
      expect(capturedGatewayOptions?['order_id'], 'order_srv_001');
      expect(capturedGatewayOptions?['amount'], 850000);
      expect(capturedGatewayOptions?['key'], 'rzp_test_key');

      expect(paymentService.verifyCalls, 1);
      expect(paymentService.lastVerifyArgs?['razorpayPaymentId'], 'pay_live_999');
      expect(paymentService.lastVerifyArgs?['razorpaySignature'], 'hmac_sig_valid');
      expect(paymentService.lastVerifyArgs?['attemptId'], 'attempt_001');
      expect(paymentService.lastVerifyArgs?['reservationToken'], 'res_tok_001');
      expect(paymentService.lastVerifyArgs?['invoiceId'], 'inv_001');

      expect(succeededTxId, 'pay_live_999');
    });

    testWidgets('does not verify signature or succeed when gateway cancels/fails', (tester) async {
      final paymentService = _FakePaymentService(
        orderResponse: {
          'orderId': 'order_srv_002',
          'attemptId': 'attempt_002',
          'reservationToken': 'res_tok_002',
          'invoiceId': 'inv_002',
          'keyId': 'rzp_test_key',
          'amountPaise': 500000,
          'currency': 'INR',
        },
        verifyResult: true,
      );

      String? succeededTxId;

      await tester.pumpWidget(
        _wrapSheet(
          RazorpayCheckoutSheet(
            amount: 5000,
            bookingId: 'bkg_002',
            studentId: 'stu_002',
            paymentService: paymentService,
            onPaymentSuccess: (txId) => succeededTxId = txId,
            gatewayRunner: (_) async =>
                const GatewayCheckoutOutcome.failure('User cancelled checkout'),
          ),
        ),
      );

      await tester.tap(find.text('Open Checkout'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pay ₹5000 via Razorpay'));
      await tester.pumpAndSettle();

      expect(paymentService.createOrderCalls, 1);
      expect(paymentService.verifyCalls, 0);
      expect(succeededTxId, isNull);
      expect(find.text('User cancelled checkout'), findsOneWidget);
      expect(find.text('Retry Razorpay Checkout'), findsOneWidget);
    });

    testWidgets('fails closed when server signature verification returns false', (tester) async {
      final paymentService = _FakePaymentService(
        orderResponse: {
          'orderId': 'order_srv_003',
          'attemptId': 'attempt_003',
          'reservationToken': 'res_tok_003',
          'invoiceId': 'inv_003',
          'keyId': 'rzp_test_key',
          'amountPaise': 500000,
          'currency': 'INR',
        },
        verifyResult: false,
      );

      String? succeededTxId;

      await tester.pumpWidget(
        _wrapSheet(
          RazorpayCheckoutSheet(
            amount: 5000,
            bookingId: 'bkg_003',
            studentId: 'stu_003',
            paymentService: paymentService,
            onPaymentSuccess: (txId) => succeededTxId = txId,
            gatewayRunner: (_) async => const GatewayCheckoutOutcome.success(
              paymentId: 'pay_tampered',
              orderId: 'order_srv_003',
              signature: 'bad_sig',
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Checkout'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pay ₹5000 via Razorpay'));
      await tester.pumpAndSettle();

      expect(paymentService.verifyCalls, 1);
      expect(succeededTxId, isNull);
      expect(
        find.text('Server signature verification failed. Payment was not certified.'),
        findsOneWidget,
      );
    });

    testWidgets('does not invoke gateway when order creation fails', (tester) async {
      final paymentService = _FakePaymentService(orderResponse: null);
      bool gatewayCalled = false;

      await tester.pumpWidget(
        _wrapSheet(
          RazorpayCheckoutSheet(
            amount: 5000,
            bookingId: 'bkg_004',
            studentId: 'stu_004',
            paymentService: paymentService,
            onPaymentSuccess: (_) {},
            gatewayRunner: (_) async {
              gatewayCalled = true;
              return const GatewayCheckoutOutcome.failure('Should not run');
            },
          ),
        ),
      );

      await tester.tap(find.text('Open Checkout'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pay ₹5000 via Razorpay'));
      await tester.pumpAndSettle();

      expect(paymentService.createOrderCalls, 1);
      expect(gatewayCalled, isFalse);
      expect(find.text('Retry Razorpay Checkout'), findsOneWidget);
    });
  });

  group('BankPaymentService payment history', () {
    test('returns empty list without synthetic mock records when query fails', () async {
      final fakeClient = SupabaseClient('https://blocked-nonprod.invalid', 'invalid-key');
      final service = BankPaymentService(client: fakeClient);

      final history = await service.fetchPaymentHistory('student-test-id');
      expect(history, isEmpty);
    });
  });
}
