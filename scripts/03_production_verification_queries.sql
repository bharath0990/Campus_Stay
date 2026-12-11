-- ============================================================================
-- CAMPUSSTAY — STAGE 5: POST-DEPLOYMENT VERIFICATION & HEALTH-CHECK QUERIES
-- File: scripts/03_production_verification_queries.sql
-- Target: Supabase Production Database (qynghqgbitcbczvfervg)
-- Purpose: Read-only verification queries to assert complete schema, RLS, and security health.
-- Run Order: Execute AFTER completing post-migration backfill.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. TOTAL PUBLIC BASE TABLES COUNT (Must Return Exactly 38)
-- ----------------------------------------------------------------------------
SELECT 
  count(*) AS total_tables,
  CASE WHEN count(*) = 38 THEN 'PASS: Exactly 38 tables verified' 
       ELSE 'FAIL: Table count mismatch' END AS status
FROM information_schema.tables 
WHERE table_schema = 'public' AND table_type = 'BASE TABLE';

-- ----------------------------------------------------------------------------
-- 2. FUNCTION OVERLOAD VERIFICATION (Must Return Exactly 1 Function)
-- Asserts that the legacy 8-parameter overload is gone and only the 13-parameter version remains
-- ----------------------------------------------------------------------------
SELECT 
  routine_name, 
  count(*) AS overload_count,
  CASE WHEN count(*) = 1 THEN 'PASS: No overload collisions' 
       ELSE 'FAIL: Function is overloaded!' END AS status
FROM information_schema.routines 
WHERE routine_schema = 'public' 
  AND routine_name = 'record_verified_rent_payment'
GROUP BY routine_name;

-- ----------------------------------------------------------------------------
-- 3. PERMISSION RESTRICTION VERIFICATION (Must Return 0 Rows for anon/public)
-- Asserts that public and anon have zero execute privileges on certification RPC
-- ----------------------------------------------------------------------------
SELECT 
  grantee, 
  routine_name, 
  privilege_type
FROM information_schema.routine_privileges 
WHERE routine_schema = 'public' 
  AND routine_name = 'record_verified_rent_payment' 
  AND grantee IN ('PUBLIC', 'anon', 'authenticated');
-- EXPECTATION: 0 rows returned

-- ----------------------------------------------------------------------------
-- 4. ROW LEVEL SECURITY (RLS) AUDIT (Must Return 0 Rows)
-- Asserts that every single public table has RLS explicitly enabled
-- ----------------------------------------------------------------------------
SELECT 
  tablename, 
  rowsecurity,
  'FAIL: RLS is disabled on this table!' AS alert
FROM pg_tables 
WHERE schemaname = 'public' AND rowsecurity = false;
-- EXPECTATION: 0 rows returned

-- ----------------------------------------------------------------------------
-- 5. ACTIVE COMMISSION RULE VERIFICATION
-- Asserts that exactly 1 active rule exists with 5% rate and priority 1
-- ----------------------------------------------------------------------------
SELECT 
  id, 
  rule_name, 
  commission_type, 
  rate, 
  priority, 
  is_active, 
  valid_from,
  CASE WHEN is_active = true AND priority = 1 AND rate = 5.00 
       THEN 'PASS: Active 5% rule preserved with top priority'
       ELSE 'WARNING: Check commission rule priority/rate' END AS verification_status
FROM public.platform_commission_rules 
WHERE is_active = true;

-- ----------------------------------------------------------------------------
-- 6. DOUBLE-ENTRY LEDGER READINESS CHECK
-- Asserts that financial_ledger_entries table exists and anti-tamper trigger is active
-- ----------------------------------------------------------------------------
SELECT 
  trigger_name, 
  event_manipulation, 
  event_object_table, 
  action_statement 
FROM information_schema.triggers 
WHERE event_object_schema = 'public' 
  AND event_object_table = 'financial_ledger_entries'
  AND trigger_name = 'trg_prevent_ledger_tampering';
-- EXPECTATION: Exactly 2 rows (UPDATE and DELETE blocked)

