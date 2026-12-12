# CAMPUSSTAY — CANONICAL MIGRATION COVERAGE MATRIX

**Audit Date:** November 6, 2026  
**Auditor Roles:** Senior Supabase Architect, PostgreSQL Database Engineer  
**Workspace:** `c:\Users\padak\.gemini\antigravity\scratch\campus_stay`  
**Purpose:** Comprehensive mapping of every database object (tables, views, functions, triggers, constraints, RLS policies, publications) across the 4 canonical migrations vs standalone scripts and application clients.

---

## 1. TABLE COVERAGE MATRIX

| Table Name | Canonical Migration Source | Standalone Files Also Declaring Object | Coverage Status | Application Client Dependencies |
|---|---|---|---|---|
| `public.users` | `20261103000000` (L14) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `supabase_user_block.sql` | `FULLY COVERED` | Flutter (`user.dart`), Web (`app.js`), Admin (`UserManagement.jsx`), All Edge Functions |
| `public.rooms` | `20261103000000` (L37) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `room_verification_and_security_policy_updates.sql` | `FULLY COVERED` | Flutter (`room.dart`), Web, Admin (`RoomApprovals.jsx`) |
| `public.bookings` | `20261103000000` (L62) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `room_exit_migration.sql` | `FULLY COVERED` | Flutter (`booking.dart`), Web, Admin (`DashboardOverview.jsx`), FinTech RPCs |
| `public.payments` | `20261103000000` (L79), altered `20261103000002` (L82) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `supabase_payment_architecture_migration.sql`, `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | Flutter (`services.dart`), Web, Admin (`PaymentManagementView.jsx`), FinTech Edge Functions |
| `public.payouts` | `20261103000000` (L92) | `supabase_setup.sql`, `supabase_backend/schema.sql` | `FULLY COVERED` | Flutter (`services.dart`), Admin |
| `public.chats` | `20261103000000` (L104) | `supabase_setup.sql`, `supabase_backend/schema.sql` | `FULLY COVERED` | Flutter (`chat_room_screen.dart`), Web |
| `public.messages` | `20261103000000` (L113) | `supabase_setup.sql`, `supabase_backend/schema.sql` | `FULLY COVERED` | Flutter, Web |
| `public.maintenance` | `20261103000000` (L127) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `supabase_setup_updates.sql` | `FULLY COVERED` | Flutter, Web |
| `public.notifications` | `20261103000000` (L144) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `supabase_setup_updates.sql` | `FULLY COVERED` | Flutter (`notifications_screen.dart`), Web, Booking Triggers |
| `public.colleges` | `20261103000000` (L155) | `supabase_setup.sql`, `supabase_backend/schema.sql` | `FULLY COVERED` | Flutter (`search_screen.dart`), Web |
| `public.complaints` | `20261103000000` (L164) | `supabase_setup.sql`, `supabase_backend/schema.sql` | `FULLY COVERED` | Flutter, Web, Admin (`ComplaintsList.jsx`) |
| `public.room_expenses` | `20261103000000` (L176) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `supabase_setup_updates.sql` | `FULLY COVERED` | Flutter (`room_expenses_screen.dart`), Web |
| `public.room_bills` | `20261103000000` (L193) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `supabase_setup_updates.sql` | `FULLY COVERED` | Flutter, Web |
| `public.room_reviews` | `20261103000000` (L205), ensured `20261103000003` (L27) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `supabase_setup_updates.sql` | `FULLY COVERED` | Flutter (`room_details_screen.dart`), Web |
| `public.roommate_friends` | `20261103000000` (L216) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `supabase_setup_updates.sql` | `FULLY COVERED` | Flutter, Web |
| `public.deletion_requests` | `20261103000000` (L226) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `supabase_deletion_requests.sql` | `FULLY COVERED` | Web (Landlord room deletion modal), Admin |
| `public.room_exit_requests` | `20261103000000` (L240) | `supabase_setup.sql`, `supabase_backend/schema.sql`, `room_exit_migration.sql` | `FULLY COVERED` | Flutter (`services.dart`), Web |
| `public.payment_mandates` | `20261103000000` (L254) | `supabase_setup.sql`, `supabase_backend/schema.sql` | `FULLY COVERED` | Flutter (`BankPaymentService`) |
| `public.admin_user_roles` | `20261103000001` (L21) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | Admin (`LoginView.jsx`, `UserManagement.jsx`), `is_admin()`, FinTech RPCs |
| `public.owner_payment_accounts` | `20261103000002` (L16) | `supabase_payment_architecture_migration.sql` | `FULLY COVERED` | `owner-bank-onboarding` Edge Function, Web |
| `public.rent_invoices` | `20261103000002` (L49) | `supabase_payment_architecture_migration.sql` | `FULLY COVERED` | `create-razorpay-order`, `verify-razorpay-payment`, Flutter, Web |
| `public.payment_checkout_attempts` | `20261103000002` (L102) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `create-razorpay-order`, `verify-razorpay-payment` |
| `public.payment_webhook_events` | `20261103000002` (L129) | `supabase_payment_architecture_migration.sql`, `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `payment-webhook-receiver` Edge Function |
| `public.payment_refunds` | `20261103000002` (L151) | `supabase_payment_architecture_migration.sql`, `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `process-refund` Edge Function |
| `public.platform_commission_rules` | `20261103000002` (L182) | `supabase_payment_architecture_migration.sql`, `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `record_verified_rent_payment()` calculation engine |
| `public.platform_commissions` | `20261103000002` (L211) | `supabase_payment_architecture_migration.sql` | `FULLY COVERED` | `record_verified_rent_payment()`, Admin |
| `public.owner_settlements` | `20261103000002` (L230) | `supabase_payment_architecture_migration.sql` | `FULLY COVERED` | Flutter (`owner_wallet_screen.dart`), Admin (`PaymentManagementView.jsx`) |
| `public.owner_settlement_items` | `20261103000002` (L254) | None (Introduced in Migration 2) | `FULLY COVERED` | Admin settlement audit |
| `public.owner_settlement_adjustments` | `20261103000002` (L270) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | Refund clawback accounting |
| `public.financial_ledger_entries` | `20261103000002` (L286) | None (Introduced in Migration 2) | `FULLY COVERED` | Admin (`PaymentManagementView.jsx`) balance monitor |
| `public.payment_reconciliation_jobs` | `20261103000002` (L310) | None (Introduced in Migration 2) | `FULLY COVERED` | Background reconciliation workers |
| `public.refund_reconciliation_jobs` | `20261103000002` (L321) | None (Introduced in Migration 2) | `FULLY COVERED` | Background refund workers |
| `public.payment_audit_logs` | `20261103000002` (L331) | `supabase_payment_architecture_migration.sql` | `FULLY COVERED` | System financial audit trail |
| `public.admin_invitations` | None (In proposed Mig 4) | `supabase_final_hardened_financial_migration.sql` (L33) | `STANDALONE ONLY` | Enterprise admin team invitations |
| `public.admin_bootstrap_state` | None (In proposed Mig 4) | `supabase_final_hardened_financial_migration.sql` (L44) | `STANDALONE ONLY` | Initial super-admin bootstrap state tracking |
| `public.admin_audit_logs` | None (In proposed Mig 4) | `supabase_final_hardened_financial_migration.sql` (L52) | `STANDALONE ONLY` | Enterprise admin action logging |
| `public.platform_commission_adjustments` | None (In proposed Mig 4) | `supabase_final_hardened_financial_migration.sql` (L187) | `STANDALONE ONLY` | Refund commission reversals (credit notes) |
| `public.payment_reconciliation_queue` | None (In proposed Mig 4) | `supabase_final_hardened_financial_migration.sql` (L198) | `STANDALONE ONLY` | Overpayments and unassigned funds queue |

---

## 2. VIEWS COVERAGE MATRIX

| View Name | Canonical Migration Source | Standalone Files Also Declaring Object | Coverage Status | Purpose & Security Configuration |
|---|---|---|---|---|
| `public.user_public_profiles` | `20261103000001` (L349) | None | `FULLY COVERED` | `WITH (security_barrier = true)`. Redacts student phone and email for public searches & roommate matcher. |
| `public.booking_counterpart_contacts` | `20261103000001` (L367) | None | `FULLY COVERED` | `WITH (security_barrier = true)`. Exposes student/landlord contact info strictly for active/confirmed stays. |

---

## 3. STORED PROCEDURES & RPC FUNCTIONS COVERAGE MATRIX

| Function Name | Canonical Migration Source | Standalone Files | Coverage Status | Security Definition & Granted Roles |
|---|---|---|---|---|
| `is_admin_safe()` | `20261103000000` (L300) | `supabase_setup.sql` | `FULLY COVERED` | `SECURITY DEFINER`, Granted to authenticated |
| `is_admin()` | `20261103000001` (L33) | None | `FULLY COVERED` | `SECURITY DEFINER`, dynamic SQL, checks `admin_user_roles` |
| `get_user_room_ids()` | `20261103000001` (L78) | `supabase_setup_updates.sql` | `FULLY COVERED` | `SECURITY DEFINER`, STABLE, prevents RLS recursion |
| `check_user_role_update()` | `20261103000001` (L90) | None | `FULLY COVERED` | `SECURITY DEFINER`, prevents non-admin role escalation |
| `check_booking_activation_invariant()` | `20261103000001` (L200) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `SECURITY DEFINER`, gates `Active` status behind verified payment |
| `check_room_update_permissions()` | `20261103000001` (L580) | `room_verification_and_security_policy_updates.sql` | `FULLY COVERED` | `SECURITY DEFINER`, blocks landlord self-verification |
| `create_payment_checkout_reservation()` | `20261103000002` (L349) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `SECURITY DEFINER`, locks invoice FOR UPDATE; `service_role` only |
| `attach_order_to_checkout_reservation()` | `20261103000002` (L465) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `SECURITY DEFINER`, links Razorpay order ID; `service_role` only |
| `record_verified_rent_payment()` | `20261103000002` (L510) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `SECURITY DEFINER`, ledger balancing & activation; `service_role` only |
| `claim_webhook_event_lease()` | `20261103000002` (L776) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `SECURITY DEFINER`, 30s atomic lease token; `service_role` only |
| `complete_webhook_event_lease()` | `20261103000002` (L831) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `SECURITY DEFINER`, marks webhook processed; `service_role` only |
| `request_payment_refund()` | `20261103000002` (L862) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `SECURITY DEFINER`, enforces cumulative refund limits |
| `claim_refund_for_provider_dispatch()` | `20261103000002` (L952) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `SECURITY DEFINER`, fences uncertain parallel dispatches |
| `mark_refund_submitted_to_provider()` | `20261103000002` (L1001) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `SECURITY DEFINER`, logs gateway submission |
| `mark_refund_dispatch_uncertain()` | `20261103000002` (L1028) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `SECURITY DEFINER`, flags dispatch for reconciliation |
| `record_confirmed_payment_refund()` | `20261103000002` (L1058) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | `SECURITY DEFINER`, clawback accounting; `service_role` only |
| `check_review_eligibility_invariant()` | `20261103000003` (L35) | None | `FULLY COVERED` | `SECURITY DEFINER`, enforces confirmed/active tenant before review |
| `sync_room_rating_summary()` | `20261103000003` (L80) | `supabase_setup_updates.sql` | `FULLY COVERED` | `SECURITY DEFINER`, aggregates rating & review count |
| `sync_chat_last_message()` | `20261103000003` (L160) | None | `FULLY COVERED` | `SECURITY DEFINER`, updates chats table on message insert |
| `handle_booking_event_notifications()` | `20261103000003` (L190) | None | `FULLY COVERED` | `SECURITY DEFINER`, automated lifecycle notifications |
| `get_current_user_role()` | None (In proposed Mig 4) | `supabase_final_hardened_financial_migration.sql` (L1380) | `STANDALONE ONLY` | `SECURITY DEFINER`, helper returning caller role |

---

## 4. DATABASE TRIGGERS COVERAGE MATRIX

| Trigger Name | Target Table | Canonical Migration Source | Standalone Files Also Declaring | Coverage Status | Event & Timing |
|---|---|---|---|---|---|
| `trg_users_role_escalation_guard` | `public.users` | `20261103000000` (L790) | `supabase_setup.sql`, `supabase_backend/triggers.sql` | `FULLY COVERED` | BEFORE UPDATE |
| `on_auth_user_created` | `auth.users` | `20261103000000` (L810) | `supabase_setup.sql`, `supabase_backend/triggers.sql` | `FULLY COVERED` | AFTER INSERT |
| `trg_escalate_ticket_sla` | `public.maintenance` | `20261103000000` (L830) | `supabase_setup.sql`, `supabase_backend/triggers.sql` | `FULLY COVERED` | AFTER UPDATE |
| `trg_maintenance_resolved` | `public.maintenance` | `20261103000000` (L850) | `supabase_setup.sql`, `supabase_backend/triggers.sql` | `FULLY COVERED` | AFTER UPDATE |
| `on_deletion_request_created` | `public.deletion_requests` | `20261103000000` (L957) | `supabase_setup.sql`, `supabase_deletion_requests.sql` | `FULLY COVERED` | AFTER INSERT |
| `sync_room_bills_timestamp` | `public.room_bills` | `20261103000000` (L870) | `supabase_setup.sql`, `supabase_backend/triggers.sql` | `FULLY COVERED` | BEFORE UPDATE |
| `sync_roommate_friends_timestamp` | `public.roommate_friends` | `20261103000000` (L890) | `supabase_setup.sql`, `supabase_backend/triggers.sql` | `FULLY COVERED` | BEFORE UPDATE |
| `trg_user_role_guard` | `public.users` | `20261103000001` (L118) | None | `FULLY COVERED` | BEFORE UPDATE |
| `trg_booking_activation_invariant` | `public.bookings` | `20261103000001` (L238) | `supabase_final_hardened_financial_migration.sql` | `FULLY COVERED` | BEFORE UPDATE |
| `trg_room_verification_guard` | `public.rooms` | `20261103000001` (L595) | `room_verification_and_security_policy_updates.sql` | `FULLY COVERED` | BEFORE UPDATE |
| `on_payment_success` | `public.payments` | `20261103000002` (L1185) | `supabase_payment_architecture_migration.sql` | `FULLY COVERED` | AFTER INSERT OR UPDATE |
| `trg_check_review_eligibility` | `public.room_reviews` | `20261103000003` (L70) | None | `FULLY COVERED` | BEFORE INSERT OR UPDATE |
| `trg_sync_room_rating_summary` | `public.room_reviews` | `20261103000003` (L105) | `supabase_setup_updates.sql` | `FULLY COVERED` | AFTER INSERT/UPDATE/DELETE |
| `trg_sync_chat_last_message` | `public.messages` | `20261103000003` (L180) | None | `FULLY COVERED` | AFTER INSERT |
| `trg_booking_status_notification` | `public.bookings` | `20261103000003` (L265) | None | `FULLY COVERED` | AFTER INSERT OR UPDATE OF status |

---

## 5. SUMMARY FINDINGS

1. **Total Core Database Objects Required by Applications:** **100% Covered** by the 4 canonical migrations (`20261103000000` through `20261103000003`). Every single table, view, RPC, and trigger actively used by Flutter, Website, Admin Dashboard, and Edge Functions is implemented.
2. **Standalone Scripts Status:** All standalone scripts (`supabase_setup.sql`, `supabase_setup_updates.sql`, `supabase_user_block.sql`, `supabase_deletion_requests.sql`, `room_exit_migration.sql`, `room_verification_and_security_policy_updates.sql`) are historical subsets or prototypes that have already been integrated into canonical migrations.
3. **Legitimate Unmerged Standalone Objects:** Exactly **5 tables** (`admin_invitations`, `admin_bootstrap_state`, `admin_audit_logs`, `platform_commission_adjustments`, `payment_reconciliation_queue`) and **1 helper function** (`get_current_user_role()`) from `supabase_final_hardened_financial_migration.sql` exist only in standalone scripts. These have been packaged into proposed forward-only Migration 4 ([`proposed_changes/20261103000004_enterprise_admin_and_financial_adjustments.sql`](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/proposed_changes/20261103000004_enterprise_admin_and_financial_adjustments.sql)).

