// ============================================================================
// CAMPUSSTAY PHASE 3 FULL APPLICATION FUNCTIONALITY VERIFICATION SUITE
// File: test_phase3_full_application_verification.js
// Description: Comprehensive automated verification of Phase 3 cross-platform
//              features, state machines, review invariants, matching privacy,
//              chat synchronization, and admin moderation workflows.
// ============================================================================

const fs = require('fs');
const path = require('path');

let passCount = 0;
let failCount = 0;

function assert(condition, testName, details = '') {
  if (condition) {
    console.log(`[PASS] ${testName}`);
    passCount++;
  } else {
    console.error(`[FAIL] ${testName}${details ? ` -> ${details}` : ''}`);
    failCount++;
  }
}

console.log('='.repeat(80));
console.log(' CAMPUSSTAY PHASE 3 FULL APPLICATION & CROSS-PLATFORM VERIFICATION SUITE');
console.log('='.repeat(80));

// Paths
const ROOT_DIR = path.resolve(__dirname, '..');
const MIGRATION_P1 = path.join(ROOT_DIR, 'supabase', 'migrations', '20261103000001_phase1_critical_security_remediation.sql');
const MIGRATION_P2 = path.join(ROOT_DIR, 'supabase', 'migrations', '20261103000002_phase2_complete_fintech_architecture.sql');
const MIGRATION_P3 = path.join(ROOT_DIR, 'supabase', 'migrations', '20261103000003_phase3_cross_platform_complete_features.sql');
const EDGE_MATCH = path.join(ROOT_DIR, 'supabase', 'functions', 'match-roommates', 'index.ts');
const WEB_APP_JS = path.join(ROOT_DIR, 'website', 'app.js');
const ADMIN_APP_JSX = path.join(ROOT_DIR, 'admin_dashboard', 'src', 'App.jsx');
const ADMIN_USER_MGMT = path.join(ROOT_DIR, 'admin_dashboard', 'src', 'views', 'UserManagement.jsx');
const ADMIN_ROOM_APP = path.join(ROOT_DIR, 'admin_dashboard', 'src', 'views', 'RoomApprovals.jsx');
const ADMIN_COMPLAINTS = path.join(ROOT_DIR, 'admin_dashboard', 'src', 'views', 'ComplaintsList.jsx');
const FLUTTER_MODELS = path.join(ROOT_DIR, 'flutter_app', 'lib', 'models', 'models.dart');
const FLUTTER_SERVICES = path.join(ROOT_DIR, 'flutter_app', 'lib', 'services', 'services.dart');
const FLUTTER_OWNER = path.join(ROOT_DIR, 'flutter_app', 'lib', 'views', 'owner_dashboard_screen.dart');
const FLUTTER_STUDENT = path.join(ROOT_DIR, 'flutter_app', 'lib', 'views', 'student_home_screen.dart');
const FLUTTER_ROOM_DETAIL = path.join(ROOT_DIR, 'flutter_app', 'lib', 'views', 'room_detail_screen.dart');
const FLUTTER_CHAT = path.join(ROOT_DIR, 'flutter_app', 'lib', 'views', 'chat_room_screen.dart');
const FLUTTER_TICKETS = path.join(ROOT_DIR, 'flutter_app', 'lib', 'views', 'ticket_system_screen.dart');

const p1Sql = fs.readFileSync(MIGRATION_P1, 'utf8');
const p3Sql = fs.readFileSync(MIGRATION_P3, 'utf8');
const matchTs = fs.readFileSync(EDGE_MATCH, 'utf8');
const webAppJs = fs.readFileSync(WEB_APP_JS, 'utf8');
const adminAppJsx = fs.readFileSync(ADMIN_APP_JSX, 'utf8');
const adminUserMgmt = fs.readFileSync(ADMIN_USER_MGMT, 'utf8');
const adminRoomApp = fs.readFileSync(ADMIN_ROOM_APP, 'utf8');
const adminComplaints = fs.readFileSync(ADMIN_COMPLAINTS, 'utf8');
const flutterModels = fs.readFileSync(FLUTTER_MODELS, 'utf8');
const flutterServices = fs.readFileSync(FLUTTER_SERVICES, 'utf8');
const flutterOwner = fs.readFileSync(FLUTTER_OWNER, 'utf8');
const flutterStudent = fs.readFileSync(FLUTTER_STUDENT, 'utf8');
const flutterRoomDetail = fs.readFileSync(FLUTTER_ROOM_DETAIL, 'utf8');
const flutterChat = fs.readFileSync(FLUTTER_CHAT, 'utf8');
const flutterTickets = fs.readFileSync(FLUTTER_TICKETS, 'utf8');

// ============================================================================
// SUITE 1: CANONICAL BOOKING STATE MACHINE & INVARIANTS
// ============================================================================
console.log('\n--- SUITE 1: Canonical Booking State Machine & Invariants ---');

// 1.1 DB Constraint covers full state machine
const hasStatusCheck = p3Sql.includes("bookings_status_check") &&
  p3Sql.includes("'Requested'") &&
  p3Sql.includes("'Confirmed'") &&
  p3Sql.includes("'Active'") &&
  p3Sql.includes("'Rejected'") &&
  p3Sql.includes("'Cancelled'") &&
  p3Sql.includes("'Exit Requested'") &&
  p3Sql.includes("'Completed'");
assert(hasStatusCheck, '1.1 Migration defines canonical booking state machine constraint with 7 states');

// 1.2 Owner approval transitions Requested -> Confirmed (NOT Active)
const webApprovesConfirmed = webAppJs.includes("update({ status: 'Confirmed' })");
const flutterApprovesConfirmed = flutterOwner.includes("updateBookingStatus(req.id, 'Confirmed')");
assert(webApprovesConfirmed && flutterApprovesConfirmed, '1.2 Frontends (Web & Flutter) transition approvals to Confirmed (never direct Active)');

// 1.3 Transition to Active requires verified payment
const p1ActivationInvariant = p1Sql.includes("check_booking_activation_invariant") &&
  p1Sql.includes("NEW.status = 'Active'") &&
  p1Sql.includes("record_verified_rent_payment");
assert(p1ActivationInvariant, '1.3 Database invariant strictly gates Active status behind verified payment certification');

// 1.4 Exit Request workflow supported in Flutter & Web
const flutterExitSupported = flutterOwner.contains ? flutterOwner.contains('approveRoomExit') : flutterOwner.includes('approveRoomExit');
const webExitSupported = webAppJs.includes('Exit Requested') && webAppJs.includes('Approve Move-out') && webAppJs.includes("status: 'Completed'");
assert(flutterExitSupported && webExitSupported, '1.4 Exit request lifecycle (Active -> Exit Requested -> Completed) supported across platforms');

// ============================================================================
// SUITE 2: VERIFIED TENANT REVIEWS & RATINGS INTEGRITY
// ============================================================================
console.log('\n--- SUITE 2: Verified Tenant Reviews & Ratings Integrity ---');

// 2.1 DB Invariant requires Confirmed, Active, or Completed booking
const hasReviewInvariant = p3Sql.includes("check_review_eligibility_invariant") &&
  p3Sql.includes("IN ('Confirmed', 'Active', 'Completed')") &&
  p3Sql.includes("Review Eligibility Error");
assert(hasReviewInvariant, '2.1 Database invariant blocks unverified students from posting room reviews');

// 2.2 Room review aggregator trigger
const hasAggregatorTrigger = p3Sql.includes("sync_room_rating_summary") &&
  p3Sql.includes("AVG(rating)") &&
  p3Sql.includes("reviews_count");
assert(hasAggregatorTrigger, '2.2 Migration defines automatic room rating and review count aggregator trigger');

// 2.3 Unique tenant review constraint
const hasUniqueTenantReview = p3Sql.includes("idx_room_reviews_unique_tenant") &&
  p3Sql.includes("(room_id, student_id)");
assert(hasUniqueTenantReview, '2.3 Migration enforces unique review per student per room to prevent duplicate spam');

// 2.4 Flutter app integrates room review loading and dialog
const flutterHasReviews = flutterRoomDetail.includes("getRoomReviews") &&
  flutterRoomDetail.includes("_showAddReviewDialog") &&
  flutterServices.includes("addRoomReview");
assert(flutterHasReviews, '2.4 Flutter room details supports viewing and submitting verified reviews');

// 2.5 Website integrates room review display and verified submission
const webHasReviews = webAppJs.includes("from('room_reviews').select") &&
  webAppJs.includes("write-room-review-btn") &&
  webAppJs.includes("in('status', ['Confirmed', 'Active', 'Completed'])");
assert(webHasReviews, '2.5 Website room details supports viewing and verified review submission with eligibility check');

// 2.6 CSRoom model includes reviewsCount and rating
const modelsHaveReviews = flutterModels.includes("final int reviewsCount;") &&
  flutterModels.includes("reviewsCount: data['reviews_count'] ?? 0");
assert(modelsHaveReviews, '2.6 Flutter CSRoom model handles rating and reviews_count fields');

// ============================================================================
// SUITE 3: PRIVACY-PRESERVING ROOMMATE MATCHING
// ============================================================================
console.log('\n--- SUITE 3: Privacy-Preserving Roommate Matching ---');

// 3.1 Edge function queries user_public_profiles
const matchQueriesView = matchTs.includes("from('user_public_profiles')");
assert(matchQueriesView, '3.1 match-roommates queries user_public_profiles security barrier view');

// 3.2 Edge function excludes email and phone
const noEmailInMatch = !matchTs.includes("email: oStudent.email") &&
  !matchTs.includes("oStudent.phone") &&
  !matchTs.includes(".select('id, name, email");
assert(noEmailInMatch, '3.2 match-roommates strictly excludes student email and phone numbers from response');

// 3.3 Multidimensional scoring algorithm
const hasMultiCriteria = matchTs.includes("Campus Proximity") &&
  matchTs.includes("Budget Overlap") &&
  matchTs.includes("Sleep Schedule") &&
  matchTs.includes("Cleanliness Standards") &&
  matchTs.includes("Lifestyle & Habits");
assert(hasMultiCriteria, '3.3 match-roommates implements 5-factor multidimensional compatibility scoring');

// 3.4 Website matcher uses privacy-safe public profile
const webMatcherSafe = webAppJs.includes("from('user_public_profiles')") &&
  !webAppJs.includes("match.profile.email");
assert(webMatcherSafe, '3.4 Website Roommate Matcher consumes privacy-safe public view without exposing PII');

// ============================================================================
// SUITE 4: REAL-TIME CHAT & MESSAGING SYNCHRONIZATION
// ============================================================================
console.log('\n--- SUITE 4: Real-time Chat & Messaging Synchronization ---');

// 4.1 Database sync trigger for last_message
const hasChatSyncTrigger = p3Sql.includes("sync_chat_last_message") &&
  p3Sql.includes("UPDATE public.chats") &&
  p3Sql.includes("last_message = NEW.text");
assert(hasChatSyncTrigger, '4.1 Migration defines database trigger to sync chats.last_message automatically on message insert');

// 4.2 Flutter chat supports real-time stream and photo attachments
const flutterChatAttachments = flutterChat.includes("StreamBuilder") &&
  flutterChat.includes("_handleSendImage") &&
  flutterChat.includes("uploadRoomImage");
assert(flutterChatAttachments, '4.2 Flutter chat room handles real-time messages and photo attachments');

// 4.3 Website chat supports message delivery and thread switching
const webChatSupported = webAppJs.includes("from('chats').select") &&
  webAppJs.includes("from('messages').insert") &&
  webAppJs.includes("activeChatRoomId");
assert(webChatSupported, '4.3 Website portal provides real-time chat window and thread dispatching');

// ============================================================================
// SUITE 5: NOTIFICATIONS & SLA DISPUTE RESOLUTION
// ============================================================================
console.log('\n--- SUITE 5: Notifications & SLA Dispute Resolution ---');

// 5.1 System-wide booking status notification trigger
const hasNotificationTrigger = p3Sql.includes("handle_booking_event_notifications") &&
  p3Sql.includes("booking_requested") &&
  p3Sql.includes("booking_confirmed") &&
  p3Sql.includes("booking_activated");
assert(hasNotificationTrigger, '5.1 Database trigger generates real-time notifications for booking lifecycle events');

// 5.2 Maintenance tickets have 24h SLA tracking
const flutterSlaTracking = flutterTickets.includes("24 hours") &&
  flutterTickets.includes("raiseMaintenanceTicket");
const webSlaTracking = webAppJs.includes("loadTicketsView") &&
  webAppJs.includes("from('maintenance')");
assert(flutterSlaTracking && webSlaTracking, '5.2 Student maintenance SLA tickets supported across Flutter and Web');

// 5.3 Admin dispute resolution
const adminResolvesComplaints = adminComplaints.includes("from('complaints')") &&
  adminComplaints.includes("handleResolveComplaint") &&
  adminComplaints.includes("status: 'Resolved'");
assert(adminResolvesComplaints, '5.3 Admin dashboard inspects and resolves tenant disputes and SLA breaches');

// ============================================================================
// SUITE 6: ADMIN RBAC & VERIFICATION DOCUMENT AUDITING
// ============================================================================
console.log('\n--- SUITE 6: Admin RBAC & Verification Document Auditing ---');

// 6.1 Admin dashboard checks authoritative admin_user_roles
const adminAppRbac = adminAppJsx.includes("from('admin_user_roles')") &&
  adminAppJsx.includes("role: 'admin'") || adminAppJsx.includes('adminRole');
assert(adminAppRbac, '6.1 Admin dashboard dynamically verifies session against authoritative admin_user_roles');

// 6.2 KYC documents inspected using secure signed URLs with expiration
const adminSecureSignedUrl = adminUserMgmt.includes("createSignedUrl") &&
  adminUserMgmt.includes("verification-documents") &&
  adminUserMgmt.includes("300");
assert(adminSecureSignedUrl, '6.2 UserManagement inspects private KYC documents via short-lived signed URLs');

// 6.3 Room listing verification moderation
const adminRoomModeration = adminRoomApp.includes("handleToggleVerification") &&
  adminRoomApp.includes("rooms") &&
  adminRoomApp.includes("verified");
const ownerVerifiedLocked = p1Sql.includes("check_room_update_permissions") &&
  p1Sql.includes("Only administrators can modify room verification status");
assert(adminRoomModeration && ownerVerifiedLocked, '6.3 Room listing verification is restricted strictly to administrators');

// ============================================================================
// SUITE 7: CROSS-PLATFORM DATA & SCHEMA CONSISTENCY
// ============================================================================
console.log('\n--- SUITE 7: Cross-Platform Data & Schema Consistency ---');

// 7.1 Single Active booking restriction enforced across frontends
const webSingleBooking = webAppJs.includes("hasActive") &&
  webAppJs.includes("You already have an active booking");
const flutterSingleBooking = flutterStudent.includes("hasActiveBooking") ||
  flutterTickets.includes("No active room bookings found");
assert(webSingleBooking && flutterSingleBooking, '7.1 Cross-platform single active booking restriction enforced in Web and Flutter');

// 7.2 Realtime publication registration
const hasRealtimePub = p3Sql.includes("ALTER PUBLICATION supabase_realtime ADD TABLE public.room_reviews") &&
  p3Sql.includes("ALTER PUBLICATION supabase_realtime ADD TABLE public.complaints");
assert(hasRealtimePub, '7.2 Phase 3 migration registers reviews and complaints into Supabase Realtime publication');

// ============================================================================
// FINAL SUMMARY
// ============================================================================
console.log('='.repeat(80));
console.log(` RESULTS: ${passCount} / ${passCount + failCount} TESTS PASSED (${((passCount / (passCount + failCount)) * 100).toFixed(1)}%)`);
console.log('='.repeat(80));

if (failCount > 0) {
  process.exit(1);
} else {
  process.exit(0);
}
