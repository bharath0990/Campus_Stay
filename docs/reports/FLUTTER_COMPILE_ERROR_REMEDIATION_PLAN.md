# CampusStay — Flutter Compile Error Inspection & Remediation Plan

**Date:** December 11, 2026  
**Scope:** Read-only inspection of the 3 pre-existing Dart compile errors in `flutter_app/` (no code in these locations was modified yet).  
**Status:** Awaiting User Approval Prior to Fix Implementation.

---

## Executive Summary

Three pre-existing Dart compile-time errors block `flutter analyze` and `flutter build apk --release` in `flutter_app/`. Every affected method, caller, data model (`models.dart`), and backend Edge Function contract (`create-razorpay-order`, `verify-razorpay-payment`) was inspected so minimal fixes can be applied cleanly without guessing payment parameters or altering payment security behavior.

---

## Error 1 — `PaymentService.getOrCreateDueInvoice` Syntax Error

- **Location:** `flutter_app/lib/services/services.dart:1342`
- **Current Code:**
  ```dart
  final existing = await _client
      .from('rent_invoices')
      .select()
      .eq('booking_id', booking.id)
      .neq('status', 'Paid')
      .order('created_at', {ascending: false})
      .limit(1)
      .maybeSingle();
  ```
- **Callers Inspected:** `0` callers anywhere in `flutter_app/lib/`, `flutter_app/test/`, or `flutter_app/integration_test/`.
- **Model & Contract Verified:** `RentInvoice` (`flutter_app/lib/models/models.dart`) maps `rent_invoices` rows (`created_at`). `supabase_flutter` `2.14.1` (`PostgrestTransformBuilder.order`) accepts named parameter `ascending: false`, whereas `{ascending: false}` is a JavaScript object literal that Dart parses as an invalid `Set` literal referencing an undefined `ascending` getter.
- **Safest Minimal Correction:**
  ```dart
  .order('created_at', ascending: false)
  ```
- **Side Effects / Risk:** Zero behavioral or security side effects. Note separately that direct client `insert` into `rent_invoices` later in the same method (L1356–1369) is blocked by Phase 2 RLS (only `service_role` writes `rent_invoices`), which does not affect compilation.

---

## Error 2 — `PaymentService.triggerRazorpayPayment` / `verifyPaymentSignature` Contract Mismatch

- **Locations:**
  - Definition & call site: `flutter_app/lib/services/services.dart:1481-1505` (call at L1492–1499)
  - Callee signature: `flutter_app/lib/services/services.dart:1403-1434` (`verifyPaymentSignature`)
  - Active UI caller: `flutter_app/lib/views/student_home_screen.dart:1055` (`Pay Booking Deposit (Razorpay)` button shown when `activeBooking.status == 'Requested'`)
  - Integration test mock: `flutter_app/integration_test/app_test.dart:593` (`MockPaymentService.triggerRazorpayPayment`)
  - Sibling caller (already passing valid named params): `flutter_app/lib/views/razorpay_checkout_sheet.dart:134-143`
- **Current Failing Code (`services.dart:1481-1505`):**
  ```dart
  Future<bool> triggerRazorpayPayment(String bookingId, int amount, String studentId, {String? invoiceId}) async {
    final order = await createRazorpayOrder(bookingId: bookingId, invoiceId: invoiceId, amount: amount);
    if (order == null || order['orderId'] == null) {
      debugPrint("triggerRazorpayPayment: Server-side order creation failed.");
      return false;
    }
    final orderId = order['orderId'];
    final transactionId = 'pay_${DateTime.now().millisecondsSinceEpoch}';

    final verified = await verifyPaymentSignature(
      bookingId: bookingId,
      invoiceId: invoiceId ?? order['invoiceId'],
      razorpayOrderId: orderId,
      razorpayPaymentId: transactionId,
      razorpaySignature: 'sig_${DateTime.now().millisecondsSinceEpoch}',
      amount: amount,
    );
    ...
  ```
- **Verified Signature of `verifyPaymentSignature` (`services.dart:1403-1412`):**
  ```dart
  Future<bool> verifyPaymentSignature({
    required String bookingId,
    required String invoiceId,
    required String attemptId,
    required String reservationToken,
    required String razorpayOrderId,
    required String razorpayPaymentId,
    required String razorpaySignature,
    String method = 'Razorpay Gateway',
  })
  ```
- **Verified Edge Function Contracts:**
  - `create-razorpay-order/index.ts:213-223` returns:
    `{ success: true, attemptId, reservationToken, invoiceId, bookingId, orderId, amountPaise, currency: 'INR', keyId }`
  - `verify-razorpay-payment/index.ts:59-74` requires:
    `{ attemptId, reservationToken, bookingId, invoiceId, razorpayOrderId, razorpayPaymentId, razorpaySignature }` (plus optional `method`), and strictly validates HMAC SHA-256 (`order_id|payment_id`) + Razorpay REST capture status before invoking `record_verified_rent_payment`.
- **Two Separate Issues Identified:**
  1. **Signature Mismatch (Compile Error):** `triggerRazorpayPayment` omits required `attemptId` and `reservationToken` (even though `create-razorpay-order` already returned them in `order`), and passes undefined `amount: amount` (`verify-razorpay-payment` intentionally ignores client amounts). Additionally, `order['invoiceId']`, `order['attemptId']`, and `order['reservationToken']` must be null-checked before converting `.toString()`.
  2. **Payment Architecture Constraint (Do Not Guess/Bypass):** `triggerRazorpayPayment` currently runs without launching Razorpay Checkout UI and fabricates `pay_${ts}` / `sig_${ts}`, which the real `verify-razorpay-payment` backend rejects (`400 Cryptographic signature verification failed`). Look at how `razorpay_checkout_sheet.dart:112-143` validates `order['attemptId']` and `order['reservationToken']`.
- **Recommended Options (Wait for Explicit User Choice):**
  - **Option A — Minimal Compilation-Only Alignment (Preserves strict server authorization):**
    Keep `triggerRazorpayPayment`'s public Dart signature `(String bookingId, int amount, String studentId, {String? invoiceId})` unchanged so both `student_home_screen.dart:1055` and `integration_test/app_test.dart:593` stay compatible. Extract `attemptId`, `reservationToken`, and `invoiceId` returned by `createRazorpayOrder`, fail closed (return `false`) if any of `order['orderId']`, `order['attemptId']`, `order['reservationToken']`, or `invoiceId ?? order['invoiceId']` is null, and remove `amount: amount` from the `verifyPaymentSignature` call.
    *Note:* This resolves compilation safely without loosening signature verification or returning fake `true`, though `student_home_screen.dart:1055` will still fail server verification until replaced with a real Razorpay SDK checkout flow.
  - **Option B — Wire Real Checkout UI Flow (`RazorpayCheckoutSheet` / `razorpay_flutter`):**
    Deferred for the dedicated Payment Remediation Phase (requires adding/configuring real Razorpay Android SDK and setting Razorpay secrets in Supabase).

---

## Error 3 — `OwnerDashboardScreen` Undefined `widget.currentUser`

- **Location:** `flutter_app/lib/views/owner_dashboard_screen.dart:181-182` (inside `_showAddRoomDialog` -> `pickAndUploadImage`)
- **Current Failing Code:**
  ```dart
  final fileName = 'rooms/${widget.currentUser.uid}/${DateTime.now().millisecondsSinceEpoch}_${image.name}';
  final url = await db.uploadRoomImage(fileName, bytes, ownerId: widget.currentUser.uid);
  ```
- **Class & State Inspection (`owner_dashboard_screen.dart:17-33`):**
  ```dart
  class OwnerDashboardScreen extends StatefulWidget {
    final String userId;
    final String name;
    ...
  ```
  - `OwnerDashboardScreen` exposes `widget.userId` and `widget.name` — `widget.currentUser` does **not** exist on `OwnerDashboardScreen`.
  - Every other method in `_OwnerDashboardScreenState` (e.g., lines `65, 83, 99, 390, 522, 948, 957, 1162, 1383, 1516, 1910`) uses `widget.userId`, including `db.createRoom(ownerId: widget.userId, ...)` at line `390` inside the very same `_showAddRoomDialog`!
- **Callers Inspected:** `login_screen.dart:334`, `splash_screen.dart:53` (both pass `userId` and `name`).
- **Storage Policy Alignment Checked:** `storage.objects` INSERT policy `"room-images: isolated upload"` requires path `rooms/${auth.uid()}/...`. Using `widget.userId` matches both `db.createRoom(ownerId: widget.userId)` and the RLS folder path convention.
- **Safest Minimal Correction:**
  ```dart
  final fileName = 'rooms/${widget.userId}/${DateTime.now().millisecondsSinceEpoch}_${image.name}';
  final url = await db.uploadRoomImage(fileName, bytes, ownerId: widget.userId);
  ```
- **Side Effects / Risk:** Zero behavioral regressions; restores intended room upload path under the authenticated owner's UID folder.

---

## Summary Table

| # | File & Line | Root Cause | Minimal Fix | Alters Payment Security? |
|---|---|---|---|---|
| 1 | `flutter_app/lib/services/services.dart:1342` | JS map syntax `{ascending: false}` instead of Dart named arg | `.order('created_at', ascending: false)` | No |
| 2 | `flutter_app/lib/services/services.dart:1492-1499` | Missing `attemptId`, `reservationToken`, invalid `amount` arg | Extract `attemptId`/`reservationToken`/`invoiceId` from `order` (null-checked fail closed); drop `amount:` *(Option A)* | No (still fails closed server-side on unverified signature) |
| 3 | `flutter_app/lib/views/owner_dashboard_screen.dart:181-182` | Uses non-existent `widget.currentUser.uid` | Replace with `widget.userId` (matches L390 & RLS) | No |

*Awaiting your explicit approval before modifying any of these three locations.*
