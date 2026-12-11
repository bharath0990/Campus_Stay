# CampusStay - Real-time Student Accommodation & Roommate Matcher

CampusStay is a real-time student housing ecosystem styled with a **Red & White brand identity**. It enables college students to find nearby rooms, view interactive walking routes, match with compatible roommates based on habits, split bills, and chat with property owners and roommates in real time.

---

## 🏗️ Project Architecture

```
campus_stay/
├── supabase/
│   └── functions/               # Supabase Edge Functions (Deno / TypeScript)
│       ├── match-roommates/     # Vector compatibility scoring algorithm
│       ├── suggest-optimal-price# Dynamic pricing intelligence engine
│       ├── create-razorpay-order# Server-side signed order creation
│       ├── verify-razorpay-payment # Cryptographic HMAC SHA-256 verification
│       └── send-email/          # Transactional email dispatcher via SendGrid
│
├── supabase_backend/            # Supabase Backend Configuration
│   ├── schema.sql               # Canonical 18-table PostgreSQL DDL & Storage
│   ├── triggers.sql             # Atomic profile triggers, rating recalculation, SLA alerts
│   ├── policies.sql             # Hardened Row-Level Security (RLS) policies
│   └── functions/               # Gateway function routing
│
├── admin_dashboard/             # Vite + React Administration Panel
│   ├── src/                     # User management, approvals, complaints, SLA monitor
│   ├── index.html               # Entry layout
│   └── package.json             # React dependencies + @supabase/supabase-js
│
├── website/                     # Customer Web Portal & Landing
│   ├── index.html               # Public hero, interactive simulator, bill splitter
│   ├── app.js                   # Client portal logic + Supabase realtime integration
│   ├── styles.css               # Vanilla CSS styles & responsive layout
│   └── serve.js                 # Node.js HTTP server
│
├── flutter_app/                 # Flutter Mobile Application
│   ├── lib/
│   │   ├── main.dart            # Mobile entry point (Crimson Red & White theme)
│   │   ├── models/              # CSUser, Room, Booking, Chat, Message, Payout models
│   │   ├── services/            # Supabase auth, DB, payments, chat, maps, eKYC
│   │   └── views/               # UI screens (Home, Detail, Matcher, Expenses, Contracts)
│   └── pubspec.yaml             # Mobile dependency mappings
│
├── supabase_setup.sql           # Unified master database initialization script
└── README.md                    # Project documentation
```

---

## 📱 Core Features

1. **Student Accommodations & Proximity Sorting**: Automatically fetches student GPS location coordinates and sorts available rooms by distance using the Haversine formula.
2. **Interactive Routing Map**: Selecting a room renders a walking route overlay (OpenStreetMap / Leaflet) from the student's exact coordinates to the property.
3. **Roommate Compatibility Matcher**: Vector scoring matching algorithm evaluating budget, sleep habits, cleanliness, and social preferences.
4. **Real-time 1-on-1 & Group Chats**: Real-time communication channels between students, roommates, and landlords.
5. **Dynamic Utility & Rent Bill Splitting**: Roommates can log personal room expenses and view monthly landlord bills (electricity, maid, wifi) with split calculations.
6. **Digital Tenancy Lease Contracts**: Canvas signature pad renders hand-drawn signatures to PNG format, stored in Supabase Storage and linked to bookings.
7. **End-to-End Razorpay Gateway**: Server-side order creation and cryptographic HMAC SHA-256 payment signature verification via Supabase Edge Functions.
8. **SLA-Backed Maintenance Tickets**: Automated SLA escalation alarms and landlord trust score adjustments for unresolved issues.
9. **Administrative Oversight**: Comprehensive dashboard with TOTP MFA support, listing verification, user banning, and room deletion queue.

---

## 🛠️ Step-by-Step Setup Guide

### 1. Database Setup (Supabase)
1. Go to your [Supabase Console](https://supabase.com/) and create a new project.
2. Open the **SQL Editor** tab in the sidebar.
3. Open **[supabase_setup.sql](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/supabase_setup.sql)**, copy its contents, paste them into the SQL Editor, and click **Run**.
4. Go to **Authentication -> Providers -> Email** and ensure email authentication is active.

### 2. Configure Flutter Mobile Client
1. Copy the **Project URL** and **`anon` public API key** from your Supabase Project Settings (Settings ⚙️ -> API).
2. Open **[flutter_app/lib/main.dart](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/flutter_app/lib/main.dart#L13-L14)** and configure your credentials:
   ```dart
   await Supabase.initialize(
     url: 'https://YOUR_PROJECT_REF.supabase.co',
     anonKey: 'YOUR_LONG_ANON_PUBLIC_KEY',
   );
   ```
3. Run the app:
   ```bash
   cd flutter_app
   flutter pub get
   flutter run
   ```

### 3. Run the Admin Dashboard
1. Navigate to the `admin_dashboard/` directory.
2. In `admin_dashboard/.env`, configure:
   ```env
   VITE_SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co
   VITE_SUPABASE_ANON_KEY=YOUR_LONG_ANON_PUBLIC_KEY
   ```
3. Start the development server or build:
   ```bash
   npm install
   npm run dev
   ```

### 4. Run the Website
1. Start the HTTP server:
   ```bash
   cd website
   node serve.js
   ```
2. Open [http://localhost:8080](http://localhost:8080) in your browser.

---

## 🔐 Row-Level Security (RLS) & Security Policies

All 18 tables conform to strict PostgreSQL RLS policies:
- **`public.users`**: Profiles readable only by authenticated users. Self-escalation to `admin` role and unblocking via client update is strictly blocked by database triggers.
- **`public.rooms`**: Publicly readable for guest discovery. Insert, update, and delete are strictly enforced to verified room owners or administrators.
- **`public.bookings`**: Accessible only by the tenant student, the room owner, active roommates sharing the room, or admins.
- **`public.payments`**: Visible only to the paying student, landlord, or admin. Status updates restricted to server/admin to prevent payment forgery.
- **`public.deletion_requests`**: Owners can only request deletion for rooms they demonstrably own.
- **`public.room_exit_requests`**: Students can only request exits for bookings they hold.
- **`storage.objects` (`room-images`)**: Publicly readable; update and delete permissions are isolated to the file owner's folder prefix (`room-images/{user_id}/*`).

---

## 💳 Complete Rent Payment & Owner Settlement System

CampusStay features an enterprise-grade, RBI Payment Aggregator-compliant rent collection, platform commission, and hostel owner payout settlement engine powered by **Razorpay** and **Supabase PostgreSQL**.

### 1. Database Architecture & Ledgers
Execute **[supabase_payment_architecture_migration.sql](file:///c:/Users/padak/.gemini/antigravity/scratch/campus_stay/supabase_payment_architecture_migration.sql)** in your Supabase SQL editor:
- **`public.rent_invoices`**: Authoritative monthly dues with billing periods, due dates, breakdown (rent, utilities, maintenance, discounts) and status tracking.
- **`public.owner_payment_accounts`**: KYC and verified bank accounts with IFSC validation, account number masking (`•••• •••• 1234`), SHA-256 deduplication hashing, and Razorpay Route linked account IDs (`acc_xxxx`).
- **`public.owner_settlements`**: Settlement tracking per rent collection with provider transfer IDs, UTR references, net payable calculations, and RBI-compliant routing.
- **`public.platform_commission_rules` & `platform_commissions`**: Configurable commission engine (percentage or flat fee) with automated commission deduction ledger.
- **`public.payment_webhook_events`**: Idempotency ledger storing `X-Razorpay-Signature` verified webhook payloads.
- **`public.payment_refunds`**: Formal refund management with reversal audit trail.
- **`public.payment_audit_logs`**: Immutable FinTech audit trail recording transitions across student payments, owner settlements, and administrative overrides.
- **`public.record_verified_rent_payment(...)`**: Atomic PostgreSQL stored procedure executing payment capture, invoice fulfillment, commission ledger entry, settlement generation, and notification dispatch within a single ACID transaction.

### 2. Hardened Edge Functions (`supabase/functions/`)
Configure these environment variables in your Supabase Dashboard (**Settings -> Edge Functions -> Secrets**):
- `RAZORPAY_KEY_ID`: Your Razorpay Key ID (e.g. `rzp_test_...` or `rzp_live_...`).
- `RAZORPAY_KEY_SECRET`: Your Razorpay Secret key.
- `RAZORPAY_WEBHOOK_SECRET`: Secret configured in Razorpay Webhooks dashboard.

Edge Functions deployed:
1. **`create-razorpay-order`**: Validates authoritative invoice amounts directly from PostgreSQL to prevent client-side amount tampering. Generates Razorpay Order ID.
2. **`verify-razorpay-payment`**: Performs HMAC-SHA256 signature verification (`order_id + "|" + payment_id`) and executes `record_verified_rent_payment` RPC atomically.
3. **`payment-webhook-receiver`**: Listens for `order.paid`, `payment.captured`, and `transfer.processed` events with cryptographic webhook signature validation and idempotency checking.
4. **`owner-bank-onboarding`**: Validates Indian IFSC codes against RBI regex format `^[A-Z]{4}0[A-Z0-9]{6}$`, masks account numbers, computes deterministic hashes, and sets up Razorpay Route linked accounts.
5. **`process-refund`**: Verifies administrative permissions, interacts with Razorpay Refunds API, updates invoices, and adjusts commission ledger.

### 3. Client & Portal Implementations
- **Flutter App**:
  - `PaymentService`: Streams student invoices, owner bank accounts, and settlement ledgers.
  - `OwnerDashboardScreen`: New "Rent & Settlements" tab with bank account onboarding card, interactive bank linking modal, monthly dues breakdown, and settlement history.
  - `RazorpayCheckoutSheet`: Server-verified checkout supporting Cards, UPI, and Netbanking.
- **Website**:
  - Student Rent Portal with live monthly invoice cards and Razorpay Standard Web Checkout.
  - Owner Settlements Portal with bank account status, UTR numbers, and platform fee transparency.
  - Printable Payment Receipts with downloadable transaction summaries.
- **Admin Dashboard**:
  - Dedicated **💳 Payment Management** panel (`PaymentManagementView.jsx`) featuring:
    - **Financial Overview**: Gross volume, platform commission, net owner payouts, and transaction success rates.
    - **Owner Settlements**: Detailed ledger with manual approval, retry failed settlements, and UTR lookup.
    - **Commission Rules**: Real-time rule modifier (percentage vs fixed fees, fee caps).
    - **Refund Management**: Secure refund initiation with reason capture and transaction reversal.
    - **Dispute Resolution**: Chargeback and dispute tracking interface.
