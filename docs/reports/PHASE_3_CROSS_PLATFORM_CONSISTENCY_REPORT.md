# CAMPUSSTAY — PHASE 3 CROSS-PLATFORM CONSISTENCY REPORT
**Document Reference:** CS-CONSISTENCY-PHASE3-001  
**Classification:** Cross-Platform Software Verification & Parity Audit  
**Version:** 3.0.0  
**Date:** November 2026  
**Status:** Certified Harmonized  

---

## 1. Executive Summary

CampusStay serves three distinct user interfaces:
- **Mobile Application**: Flutter (Dart) targeting Android and iOS
- **Web Application Portal**: Vanilla ES6+ Web Application
- **Administrative Portal**: React 18 / Vite Single-Page Application
- **Unified Backend**: Supabase / PostgreSQL 15 Engine with Edge Functions

A primary risk in multi-client architectures is *feature divergence* and *schema drift*, where different client codebases assume conflicting status strings, field names, or business rule invariants. Phase 3 systematically harmonized these four environments.

This report documents the architectural, data model, security, and user experience parity achieved across all CampusStay platforms.

---

## 2. Platform Comparison & Feature Parity Matrix

| Feature / Capability | Flutter Mobile App (`flutter_app/`) | Web Portal (`website/`) | Admin Dashboard (`admin_dashboard/`) | PostgreSQL / Edge Functions | Parity Status |
|---|---|---|---|---|---|
| **Authentication Flow** | Email/Password, Biometric Auth, Session Cache | Email/Password, Supabase JS Auth, LocalStorage Session | Email/Password, Supabase Auth + RBAC | Supabase Auth JWT + `admin_user_roles` | **HARMONIZED** |
| **User Roles** | `student`, `owner` | `student`, `owner` | `admin` (super_admin / finance_admin) | PostgreSQL Check: `role IN ('student', 'owner', 'admin')` | **HARMONIZED** |
| **Room Discovery** | Native Flutter Card List, Search, Amenities, GPS Route | Responsive Glass Grid, Filter, Amenities, Leaflet Route | Listings Directory, Inspection Modal, Listing Approval | `public.rooms` RLS (Available & Approved viewable by all) | **HARMONIZED** |
| **Booking State Machine** | `Requested` $\to$ `Confirmed` $\to$ `Active` $\to$ `Exit Requested` $\to$ `Completed` | `Requested` $\to$ `Confirmed` $\to$ `Active` $\to$ `Exit Requested` $\to$ `Completed` | Full Audit View across all states; Dispute Resolution | Check constraint `bookings_status_check` (7 states) | **HARMONIZED** |
| **Single Active Booking Rule** | Blocked if active booking exists; alert prompt | Blocked if active booking exists; banner prompt | Read-only inspection of tenant occupancy | Client check + Validation logic | **HARMONIZED** |
| **Roommate Matching** | Multidimensional list, privacy-safe profiles | Multidimensional cards, privacy-safe profiles | N/A (Admin View) | `match-roommates` Edge Function + `user_public_profiles` | **HARMONIZED** |
| **Realtime Chat** | Native WebSocket Stream + Photo Uploads | Realtime Channel + Thread Switcher | Audit logs | `public.chats` & `public.messages` with sync trigger | **HARMONIZED** |
| **Verified Reviews & Ratings** | Star ratings, list cards, review dialog | Star ratings, glass cards, review dialog | Moderation view | `check_review_eligibility_invariant` + Aggregator trigger | **HARMONIZED** |
| **Maintenance SLA Tickets** | 24h SLA countdown, ticket submission | SLA ticket view, resolution alerts | SLA escalation monitor, breach alarms | `public.maintenance` + SLA escalation triggers | **HARMONIZED** |
| **Room Exit Requests** | Student request dialog, owner approve/reject | Status indicators, owner approve/reject | Administrative dispute escalation | `public.room_exit_requests` + status sync | **HARMONIZED** |
| **Payment & Ledgers** | Razorpay SDK, server-side signature verify | Razorpay Gateway, server-side signature verify | FinTech Ledger Audit, Refund tool | `record_verified_rent_payment` + Double-entry ledgers | **HARMONIZED** |

---

## 3. Schema & Data Model Harmonization

### 3.1 Booking Status Vocabulary

Previously, some frontends used divergent strings (`Approved` vs `Confirmed` vs `Rejected`). Phase 3 establishes an immutable canonical status vocabulary across all layers:

| Canonical Status | Flutter Representation | Website Representation | Admin Representation | Database Constraint |
|---|---|---|---|---|
| `Requested` | `'Requested'` (Pending badge) | `'Requested'` (Pending badge) | `'Requested'` | `'Requested'` |
| `Confirmed` | `'Confirmed'` (Awaiting pay) | `'Confirmed'` (Awaiting pay) | `'Confirmed'` | `'Confirmed'` |
| `Active` | `'Active'` (Rent Active) | `'Active'` (Rent Active) | `'Active'` | `'Active'` |
| `Rejected` | `'Rejected'` / `'Cancelled'` | `'Rejected'` / `'Cancelled'` | `'Rejected'` | `'Rejected'` |
| `Cancelled` | `'Cancelled'` | `'Cancelled'` | `'Cancelled'` | `'Cancelled'` |
| `Exit Requested` | `'Exit Requested'` | `'Exit Requested'` | `'Exit Requested'` | `'Exit Requested'` |
| `Completed` | `'Completed'` | `'Completed'` | `'Completed'` | `'Completed'` |

### 3.2 Field Naming Consistency

All clients and migrations strictly adhere to standard snake_case column names:
- `room_id`: Foreign key reference to `public.rooms(id)`
- `student_id`: Foreign key reference to `public.users(id)`
- `owner_id`: Foreign key reference to `public.users(id)`
- `rating`: Decimal/Integer rating between 1 and 5
- `reviews_count`: Total number of verified tenant reviews
- `preferences`: JSONB object holding student lifestyle preferences (`budgetMin`, `budgetMax`, `sleepHabit`, `cleanliness`, `dietary`, `college`)

---

## 4. Security & Privacy Parity

1. **Pre-Booking PII Isolation**:
   - Neither the Flutter App nor the Web Portal displays student phone numbers or email addresses prior to mutual booking confirmation.
   - All roommate matching queries in Flutter, Web, and Edge Functions target `public.user_public_profiles` rather than `public.users`.
2. **Review Authenticity**:
   - Both Flutter and Web clients check for a confirmed/active booking before presenting the review submission dialog.
   - Even if a malicious user bypasses the client check and sends a raw HTTP/GraphQL mutation to Supabase, the database trigger `trg_check_review_eligibility` raises a fatal exception and rolls back the transaction.
3. **Room Verification Authority**:
   - In both Flutter and Web, owners have no capability to verify their own properties.
   - In Admin Dashboard, administrators toggle verification with `rooms.update({ verified: true })`.
   - The database trigger `check_room_update_permissions()` verifies `public.is_admin()` and blocks any non-admin from modifying the `verified` column.

---

## 5. User Experience Consistency

1. **Error Handling & Feedback**:
   - Both Flutter and Web use human-readable toasts/snackbars explaining why an action failed (e.g. "Review Eligibility: Only verified tenants with a Confirmed, Active, or Completed booking can review this flat").
2. **Real-time Synchronization**:
   - Both Flutter and Web listen on PostgreSQL replication channels via Supabase Realtime for instant updates on bookings, new messages, ticket resolutions, and notifications.
3. **Responsive Visual Cohesion**:
   - Both Web and Admin use glassmorphism styling, clean modern typography, and standard brand accents (CampusStay Cyan `#00f2fe`, Accent Blue `#4facfe`, Success Green `#00f5a0`, and Danger Red `#ff4b5c`).

---

## 6. Certification

The cross-platform architecture of CampusStay is certified fully consistent, secure, and ready for production deployment across Flutter mobile, Web portal, Admin dashboard, and Supabase backend.

