# CAMPUSSTAY — PHASE 3 COMPLETE APPLICATION ARCHITECTURE REPORT
**Document Reference:** CS-ARCH-PHASE3-001  
**Classification:** Production Software Architecture Specification  
**Version:** 3.0.0  
**Date:** November 2026  
**Status:** Certified & Implemented  

---

## 1. Executive Summary & Cross-Platform Architecture

CampusStay is a modern, unified co-living and student housing platform operating across three interconnected clients powered by a centralized PostgreSQL/Supabase backend:

1. **Flutter Mobile Application (`flutter_app/`)**: Primary mobile experience for students and property owners on iOS and Android. Provides native biometric auth, real-time messaging, roommate compatibility discovery, booking requests, Razorpay SDK payments, and maintenance SLA tracking.
2. **Web Application Portal (`website/`)**: Full-featured vanilla ES6+ web portal for desktop and mobile web users. Supports student exploration, roommate filtering, agreement signing, payments, live chat, maintenance tickets, and landlord management.
3. **Admin Dashboard (`admin_dashboard/`)**: React 18 / Vite single-page application for platform compliance officers, trust & safety managers, and finance teams. Enforces server-side RBAC, manages property verification, reviews KYC documents, inspects SLA breaches, and oversees financial operations.
4. **Supabase Backend & Edge Runtime (`supabase/`)**: High-performance PostgreSQL 15 engine with Row-Level Security (RLS), ACID-compliant database triggers, transactional RPCs, private storage buckets, and Deno TypeScript Edge Functions for payment capture and privacy-safe roommate matching.

```mermaid
flowchart TD
    subgraph Client Layer
        F[Flutter Mobile App<br/>iOS / Android]
        W[Web Portal<br/>Vanilla ES6 / CSS3]
        A[Admin Dashboard<br/>React 18 / Vite]
    end

    subgraph API & Edge Layer
        PGRST[PostgREST Auto-REST API<br/>JWT Authentication]
        RT[Supabase Realtime Engine<br/>WebSocket Streams]
        EF1[Edge: match-roommates]
        EF2[Edge: verify-razorpay-payment]
        EF3[Edge: process-refund]
    end

    subgraph Data & Security Layer
        PG[(PostgreSQL 15 Database)]
        RLS[Row-Level Security Policies]
        TRG[Database Invariant Triggers]
        RPC[Authoritative Security-Definer RPCs]
        ST[Private Storage Buckets<br/>verification-documents]
    end

    F -->|JWT / HTTPS| PGRST
    W -->|JWT / HTTPS| PGRST
    A -->|JWT / HTTPS| PGRST
    F <-->|WSS| RT
    W <-->|WSS| RT
    A <-->|WSS| RT

    F -->|Invoke| EF1
    W -->|Invoke| EF1
    F -->|Invoke| EF2
    W -->|Invoke| EF2

    PGRST --> RLS
    EF1 --> RLS
    EF2 --> RPC
    EF3 --> RPC
    RLS --> PG
    TRG --> PG
    RPC --> PG
    A --> ST
```

---

## 2. Unified Booking State Machine & Transition Invariants

A critical defect identified in early audits was state desynchronization across platforms (e.g. some clients assuming `Approved` while others used `Confirmed`, or clients directly updating `status = 'Active'` without payment verification).

Phase 3 establishes and strictly enforces a single, canonical Booking State Machine across PostgreSQL, Flutter, Website, and Admin.

### 2.1 Canonical State Transition Graph

```mermaid
stateDiagram-v2
    [*] --> Requested: Student Submits Booking Request
    
    Requested --> Confirmed: Landlord Approves Request
    Requested --> Cancelled: Student Cancels or Landlord Declines
    Requested --> Rejected: Landlord Explicitly Rejects
    
    Confirmed --> Active: Server-Side Verified Payment (Paise Match + Signature Validated)
    Confirmed --> Cancelled: Student / Landlord Cancels Before Payment
    
    Active --> Exit_Requested: Student Submits Room Exit Request
    
    Exit_Requested --> Completed: Landlord Approves Exit & Inspects Premises
    Exit_Requested --> Active: Landlord Rejects Exit Request
    
    Completed --> [*]
    Cancelled --> [*]
    Rejected --> [*]
```

### 2.2 Formal State Transition Invariants

| From State | To State | Initiator | Verification & Invariant Requirements |
|---|---|---|---|
| `[*] (None)` | `Requested` | Student | 1. User must be authenticated student (`role = 'student'`).<br/>2. Student cannot have another `Active` or `Requested` booking.<br/>3. Room occupancy must not exceed `max_occupancy`. |
| `Requested` | `Confirmed` | Property Owner | 1. `auth.uid() = room.owner_id`.<br/>2. Booking does **NOT** become active. Moves to confirmed awaiting tenant payment. |
| `Requested` | `Cancelled` / `Rejected` | Owner or Student | Permitted anytime prior to activation. Frees pending occupancy slot. |
| `Confirmed` | `Active` | **Server-Side RPC Only** (`record_verified_rent_payment`) | **CRITICAL INVARIANT:** Direct client update `SET status = 'Active'` is strictly rejected by trigger `check_booking_activation_invariant`. Transition is only permitted when Razorpay signature is verified, amount in paise matches exact rent, and invoice is paid. |
| `Active` | `Exit Requested` | Tenant Student | Student creates exit request with move-out reason and scheduled departure date. |
| `Exit Requested` | `Completed` | Owner or Admin | Landlord inspects flat and resolves deposit return. Status marked `Completed`. Booking slot officially released. |
| `Exit Requested` | `Active` | Owner or Admin | Landlord rejects exit request due to ongoing lease obligations or dispute. |

---

## 3. Privacy-Preserving Roommate Matching System

Prior to Phase 3, the `match-roommates` Edge Function returned raw `email` addresses of students and attempted to query `public.users` directly, which failed under Phase 1 RLS locking down user rows to `auth.uid() = id`.

### 3.1 Privacy Architecture & Barrier

Phase 3 implements strict PII isolation:
1. **Security Barrier View (`public.user_public_profiles`)**: Exposes only non-sensitive student attributes (`id`, `name`, `profile_pic`, `preferences`, `trust_score`, `joined_date`).
2. **Zero PII in Pre-Booking Discovery**: Student email addresses and phone numbers are completely stripped from matching results. Contact numbers are only made accessible after a mutual booking reaches `Confirmed` or `Active` state via `public.booking_counterpart_contacts`.
3. **Execution Model**: The `match-roommates` function queries `user_public_profiles` or runs with service role while rigorously filtering out sensitive fields, returning an anonymous, compatibility-scored discovery payload.

### 3.2 Multidimensional Compatibility Scoring Algorithm

The matching engine computes a normalized compatibility score $S \in [0, 100]$ across five weighted criteria:

$$S = S_{\text{college}} + S_{\text{budget}} + S_{\text{sleep}} + S_{\text{clean}} + S_{\text{social}}$$

```mermaid
pie title Roommate Matching Scoring Weights
    "Budget Alignment" : 25
    "College / Campus Proximity" : 20
    "Sleep Schedule Compatibility" : 20
    "Cleanliness Habits" : 20
    "Social & Dietary Lifestyle" : 15
```

1. **College / Campus Alignment ($S_{\text{college}} \le 20$)**:
   - Same college or university campus: $+20$ points.
   - Cross-campus / general student: $+10$ points.
2. **Budget Overlap ($S_{\text{budget}} \le 25$)**:
   - Compares budget midpoints: $\Delta B = |\bar{B}_{\text{target}} - \bar{B}_{\text{candidate}}|$.
   - $S_{\text{budget}} = \max\left(5, 25 - \left\lfloor \frac{\Delta B}{400} \right\rfloor\right)$.
3. **Sleep Schedule ($S_{\text{sleep}} \le 20$)**:
   - Exact match (`early_bird` vs `early_bird` or `night_owl` vs `night_owl`): $+20$ points.
   - Either party `flexible`: $+14$ points.
   - Opposite polar schedules: $+6$ points.
4. **Cleanliness ($S_{\text{clean}} \le 20$)**:
   - Identical habits (`neat`, `moderate`, `relaxed`): $+20$ points.
   - Single step variance: $+12$ points.
   - Wide divergence (`neat` vs `relaxed`): $+4$ points.
5. **Lifestyle & Dietary ($S_{\text{social}} \le 15$)**:
   - Dietary alignment (`veg`, `non-veg`, `vegan`, `any`): $+8$ points.
   - Study / socializing habits alignment: $+7$ points.

---

## 4. Real-time Chat & Attachment Security Architecture

### 4.1 Authorization & Participant Isolation

1. **Conversation Creation (`public.chats`)**:
   - INSERT is restricted to participants: `WITH CHECK (auth.uid() = ANY(participants))`.
   - SELECT is restricted to participants or admins: `USING (auth.uid() = ANY(participants) OR public.is_admin())`.
2. **Message Delivery (`public.messages`)**:
   - INSERT is restricted to chat participants where `auth.uid() = sender_id`.
   - SELECT requires participant membership in the parent chat room.
3. **Automated Metadata Synchronization**:
   - PostgreSQL trigger `trg_sync_chat_last_message` automatically updates `chats.last_message` and `chats.last_message_at` upon new message insertion, ensuring instantaneous thread sorting without client race conditions.
4. **Chat Media & Attachments**:
   - Image attachments use Supabase storage with authenticated upload tokens or base64 inline encoding for offline resilience.

---

## 5. Verified Tenant Review & Rating System

To eliminate unverified spam reviews and fraudulent ratings, Phase 3 implements an ACID-compliant verification invariant for reviews.

### 5.1 Eligibility Invariant (`check_review_eligibility_invariant`)

A student can submit a review on `public.room_reviews` if and only if:
1. `auth.uid() = student_id`.
2. There exists a verified booking:
   $$\exists b \in \text{bookings} : b.\text{room\_id} = \text{NEW}.\text{room\_id} \land b.\text{student\_id} = \text{NEW}.\text{student\_id} \land b.\text{status} \in \{\text{'Confirmed'}, \text{'Active'}, \text{'Completed'}\}$$
3. Any attempt by an unverified student or third party raises a database exception:
   `Review Eligibility Error: Only verified tenants with a Confirmed, Active, or Completed booking for this room can submit a review.`

### 5.2 Dynamic Room Rating Maintenance

PostgreSQL trigger `trg_room_rating_aggregator` recalculates the average rating and review count on `public.rooms` immediately upon any review INSERT, UPDATE, or DELETE:

$$\text{Rating}_{\text{room}} = \frac{1}{N} \sum_{i=1}^{N} \text{rating}_i, \quad N = \text{COUNT}(\text{reviews})$$

---

## 6. Unified Notification & SLA Dispute Tracking

1. **Database-Driven Event Notifications**:
   A single PostgreSQL trigger `trg_booking_status_notification` monitors all state transitions on `public.bookings` and delivers targeted, real-time records into `public.notifications` for students and owners.
2. **Maintenance Tickets & SLA Monitoring**:
   - Students with active bookings file tickets in `public.maintenance`.
   - SLA clock initializes (24-hour response window).
   - If an owner fails to respond, background or real-time escalation flags the ticket as SLA Breached, reduces the landlord's trust score by 5 points, and alerts the admin team.
3. **Dispute Resolution in Admin Portal**:
   - Admins inspect disputes, review photos and conversation logs, and execute resolutions.

---

## 7. Cross-Platform Consistency Matrix

| Platform | Authentication | Booking Lifecycle | Roommate Matcher | Realtime Chat | Reviews & Ratings |
|---|---|---|---|---|---|
| **Flutter App** | Supabase Auth + Biometrics | Requested $\to$ Confirmed $\to$ Active $\to$ Exit $\to$ Completed | Edge Function + Local Fallback | Realtime WSS + Photo Attachments | View stars + Dialog review form |
| **Website Portal** | Supabase Auth + Session | Requested $\to$ Confirmed $\to$ Active $\to$ Exit $\to$ Completed | Edge Function + Public Profiles View | Realtime WSS + Thread switcher | View ratings + Review submission form |
| **Admin Dashboard** | Supabase Auth + RBAC (`admin_user_roles`) | Full Inspection + Dispute Escalation Resolution | N/A (Admin View) | Audit Logs + Disputes | Room Moderation + Listing Certification |
| **PostgreSQL Backend** | JWT Claim + RLS Policies | Trigger Invariants + Atomic RPC Activation | `user_public_profiles` View | RLS Participant Isolation + Sync Trigger | Invariant Trigger + Auto Aggregator |

---

## 8. Summary of Architectural Guarantees

1. **Zero Client-Side State Tampering**: Booking activation and room verification cannot be forced by client-side API requests.
2. **Privacy by Design**: Student contact info is concealed behind security barriers until mutual booking confirmation.
3. **Verified Review Authenticity**: Only genuine residents who have stayed in a property can rate or review it.
4. **Resilient Real-time Synchronization**: State changes propagate instantaneously via Supabase Realtime across Flutter, Web, and Admin.

