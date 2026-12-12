# CAMPUSSTAY — FINANCIAL SCHEMA COMPATIBILITY REPORT: `platform_commission_rules`

**Document Reference:** CS-MIG-AUDIT-2026-002  
**Audit Date:** November 5, 2026  
**Auditor:** Senior FinTech Database Architect & PostgreSQL Engineer  
**Status:** COMPLETE COMPATIBILITY AUDIT & FIX SPECIFICATION  
**Failing File:** `supabase_final_hardened_financial_migration.sql`  
**Failing Error:** `ERROR: 42703: column "priority" of relation "platform_commission_rules" does not exist`  

---

## 1. Executive Summary

When applying `supabase_final_hardened_financial_migration.sql`, execution halted at Step 3 on the seed insert into `public.platform_commission_rules`. 

This audit determined:
1. **The column `priority` is an essential component of CampusStay's FinTech business logic**, required by commission calculation stored procedures to evaluate rule precedence.
2. The error occurred because an earlier migration (`supabase_payment_architecture_migration.sql`) had already instantiated the table without `priority`, `valid_from`, or `valid_until`. `CREATE TABLE IF NOT EXISTS` skipped schema creation, leaving the table deficient.
3. The solution is an idempotent schema migration using `ALTER TABLE ... ADD COLUMN IF NOT EXISTS`, preserving all existing data while upgrading the table to full compatibility.

---

## 2. Comprehensive Schema Evolution for `platform_commission_rules`

| Column Name | Legacy Schema (`supabase_payment_architecture_migration.sql`) | Hardened Schema (`supabase_final_hardened_financial_migration.sql`) | Canonical Phase 2 (`supabase/migrations/20261103000002_...`) | Purpose in Architecture |
|---|---|---|---|---|
| `id` | `uuid DEFAULT uuid_generate_v4() PRIMARY KEY` | `UUID PRIMARY KEY DEFAULT gen_random_uuid()` | `uuid DEFAULT gen_random_uuid() PRIMARY KEY` | Primary Key |
| `rule_name` | `text NOT NULL` | `VARCHAR(64) NOT NULL` | `text NOT NULL` | Human-readable rule label |
| `commission_type` | `text CHECK (commission_type IN ('percentage', 'fixed'))` | `VARCHAR(16) CHECK (...)` | `text CHECK (...)` | Percentage vs Fixed fee calculation |
| `rate` | `numeric(5,2) DEFAULT 5.00` | `NUMERIC(10, 4) CHECK (rate >= 0)` | `numeric(10, 4) DEFAULT 5.0000` | Percentage rate (e.g. 5.0000%) or fixed INR fee |
| `min_fee_paise` | `bigint DEFAULT 0` | `BIGINT DEFAULT 0` | `bigint DEFAULT 0` | Floor fee in paise (e.g. ₹500 floor) |
| `max_fee_paise` | `bigint DEFAULT 0` | `BIGINT DEFAULT 0` | `bigint DEFAULT 0` | Ceiling fee in paise (e.g. ₹5,000 cap) |
| `priority` | ❌ **MISSING** | ✅ `INTEGER NOT NULL DEFAULT 100` | ✅ `integer NOT NULL DEFAULT 100` | Rule precedence (Lower = higher precedence) |
| `valid_from` | ❌ **MISSING** | ✅ `TIMESTAMPTZ NOT NULL` | ✅ `timestamp with time zone NOT NULL` | Activation start time for time-limited rules |
| `valid_until` | ❌ **MISSING** | ✅ `TIMESTAMPTZ` | ✅ `timestamp with time zone` | Expiration time for promotional rules |
| `is_active` | `boolean DEFAULT true` | `BOOLEAN DEFAULT true` | `boolean DEFAULT true` | Master administrative enable/disable flag |
| `applicable_role` | `text DEFAULT 'owner'` | Omitted (default owner) | Omitted (default owner) | Target entity role |
| `created_by` | `uuid REFERENCES users(id)` | Omitted | `uuid REFERENCES users(id)` | Audit trail of authoring admin |
| `created_at` | `timestamptz DEFAULT now()` | `TIMESTAMPTZ DEFAULT clock_timestamp()` | `timestamptz DEFAULT timezone('utc', now())` | Creation timestamp |
| `updated_at` | `timestamptz DEFAULT now()` | Omitted | `timestamptz DEFAULT timezone('utc', now())` | Modification timestamp |

---

## 3. Is `priority` Required by Current Financial Business Logic?

### **VERDICT: YES, CRITICALLY REQUIRED.**

### Code Evidence in Stored Procedures:
In both `supabase_final_hardened_financial_migration.sql` (lines 483–490) and `supabase/migrations/20261103000002_phase2_complete_fintech_architecture.sql` (lines 607–613), the authoritative payment recording RPC selects commission rules via:

```sql
-- 5. Calculate Commission
SELECT * INTO v_rule 
FROM public.platform_commission_rules 
WHERE is_active = true 
  AND valid_from <= timezone('utc'::text, now())
  AND (valid_until IS NULL OR valid_until >= timezone('utc'::text, now()))
ORDER BY priority ASC, created_at DESC 
LIMIT 1;
```

### Business Logic Explanation:
1. **Precedence Ranking**: In CampusStay FinTech, multiple commission rules can be active simultaneously (e.g. a standard 5% platform fee with `priority = 100`, alongside a seasonal Diwali promotional 2.5% fee with `priority = 10`, or a negotiated 3% rate for an enterprise property group with `priority = 1`).
2. **Deterministic Evaluation**: Without `ORDER BY priority ASC`, PostgreSQL will return an arbitrary active rule depending on index scan order, resulting in non-deterministic fee calculations, accounting discrepancies, and platform revenue leakage.
3. **Temporal Validity**: `valid_from` and `valid_until` prevent expired promotional rates from continuing to apply.

---

## 4. Proposed Fix & Non-Destructive DDL Specification

To ensure compatibility regardless of whether `platform_commission_rules` was created by an older migration or is freshly instantiated, the migration must alter existing tables before attempting inserts.

### Exact Proposed SQL Patch:

```sql
-- Step 1: Ensure table exists
CREATE TABLE IF NOT EXISTS public.platform_commission_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    rule_name VARCHAR(64) NOT NULL,
    commission_type VARCHAR(16) NOT NULL CHECK (commission_type IN ('percentage', 'fixed')),
    rate NUMERIC(10, 4) NOT NULL CHECK (rate >= 0),
    min_fee_paise BIGINT NOT NULL DEFAULT 0 CHECK (min_fee_paise >= 0),
    max_fee_paise BIGINT NOT NULL DEFAULT 0 CHECK (max_fee_paise >= 0),
    priority INTEGER NOT NULL DEFAULT 100,
    valid_from TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    valid_until TIMESTAMPTZ,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

-- Step 2: Idempotently add missing columns for existing databases
ALTER TABLE public.platform_commission_rules 
    ADD COLUMN IF NOT EXISTS priority INTEGER NOT NULL DEFAULT 100,
    ADD COLUMN IF NOT EXISTS valid_from TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    ADD COLUMN IF NOT EXISTS valid_until TIMESTAMPTZ;

-- Step 3: Seed standard rule safely with defensive existence check
INSERT INTO public.platform_commission_rules (
    rule_name, commission_type, rate, min_fee_paise, max_fee_paise, priority, valid_from, is_active
) 
SELECT 'Standard Platform 5%', 'percentage', 5.0000, 50000, 500000, 1, '2020-01-01 00:00:00Z', true
WHERE NOT EXISTS (SELECT 1 FROM public.platform_commission_rules WHERE is_active = true);
```

### Security & Financial Integrity Implications:
- **Zero Data Loss**: `ADD COLUMN IF NOT EXISTS ... DEFAULT 100` guarantees existing custom rules remain intact with valid default priority.
- **Strict Check Constraints**: `min_fee_paise >= 0` and `max_fee_paise >= 0` protect against negative commission calculation bugs.
- **Deterministic Billing**: Guaranteed rule selection order eliminates audit discrepancies.

### Rollback Considerations:
If rollback is required:
```sql
ALTER TABLE public.platform_commission_rules 
    DROP COLUMN IF EXISTS priority,
    DROP COLUMN IF EXISTS valid_from,
    DROP COLUMN IF EXISTS valid_until;
```
*(Note: Rolling back will cause stored procedures ordering by priority to fail; rollback should only occur if the associated functions are also reverted).*

