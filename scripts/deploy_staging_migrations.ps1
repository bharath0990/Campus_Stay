<#
.SYNOPSIS
    CampusStay — Staging & Production Deployment Automation Script
.DESCRIPTION
    Automates the safe deployment pipeline according to SAFE_PRODUCTION_MIGRATION_PLAN.md:
      Stage 0: Pre-migration logical and data backups
      Stage 1: Calibration of migration baseline (repair 20261103000000)
      Stage 2: Execution of pre-migration safety hotfix (01_pre_migration_safety_hotfix.sql)
      Stage 3: Sequential execution of canonical migrations (supabase migration up)
      Stage 4: Post-migration data backfill and normalization (02_post_migration_data_backfill.sql)
      Stage 5: Health-check and integrity verification (03_production_verification_queries.sql)
.PARAMETER ProjectRef
    The Supabase project reference id (default: qynghqgbitcbczvfervg).
.PARAMETER DbUrl
    Optional PostgreSQL connection string for direct psql script execution.
#>

[CmdletBinding()]
param (
    [string]$ProjectRef = "qynghqgbitcbczvfervg",
    [string]$DbUrl = ""
)

$ErrorActionPreference = "Stop"

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host " CAMPUSSTAY — STAGING & PRODUCTION DEPLOYMENT PIPELINE" -ForegroundColor Cyan
Write-Host " Target Project: $ProjectRef" -ForegroundColor Cyan
Write-Host " Timestamp: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor Cyan
Write-Host "======================================================================" -ForegroundColor Cyan

# ----------------------------------------------------------------------------
# STAGE 0: PRE-MIGRATION BACKUP VERIFICATION
# ----------------------------------------------------------------------------
Write-Host "`n>>> STAGE 0: Verifying Pre-Migration Backups..." -ForegroundColor Yellow
$backupDir = Join-Path $PSScriptRoot "..\backups"
if (-not (Test-Path $backupDir)) {
    New-Item -ItemType Directory -Path $backupDir | Out-Null
}

$timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$schemaBackup = Join-Path $backupDir "pre_migration_schema_$timestamp.sql"
$dataBackup = Join-Path $backupDir "pre_migration_data_$timestamp.sql"

Write-Host "Dumping schema-only backup to: $schemaBackup" -ForegroundColor Gray
supabase db dump --project-ref $ProjectRef --schema public -f $schemaBackup

Write-Host "Dumping data-only backup to: $dataBackup" -ForegroundColor Gray
supabase db dump --project-ref $ProjectRef --data-only -f $dataBackup
Write-Host "✓ Backups generated successfully." -ForegroundColor Green

# ----------------------------------------------------------------------------
# STAGE 1: MIGRATION TRACKER REPAIR CALIBRATION
# ----------------------------------------------------------------------------
Write-Host "`n>>> STAGE 1: Calibrating Baseline Migration in Tracking Table..." -ForegroundColor Yellow
Write-Host "Registering 20261103000000 as applied (prevents destructive re-execution)..." -ForegroundColor Gray
supabase migration repair --project-ref $ProjectRef --status applied 20261103000000
Write-Host "✓ Baseline migration registered as applied." -ForegroundColor Green

# ----------------------------------------------------------------------------
# STAGE 2: PRE-MIGRATION SAFETY HOTFIX
# ----------------------------------------------------------------------------
Write-Host "`n>>> STAGE 2: Pre-Migration Safety Hotfix..." -ForegroundColor Yellow
$hotfixScript = Join-Path $PSScriptRoot "01_pre_migration_safety_hotfix.sql"

if ($DbUrl) {
    Write-Host "Executing 01_pre_migration_safety_hotfix.sql via psql..." -ForegroundColor Gray
    psql "$DbUrl" -f $hotfixScript
    Write-Host "✓ Pre-migration hotfix executed." -ForegroundColor Green
} else {
    Write-Host "ACTION REQUIRED: Run the contents of:" -ForegroundColor Magenta
    Write-Host "  $hotfixScript" -ForegroundColor White
    Write-Host "in your Supabase Dashboard SQL Editor (or pass -DbUrl to this script)." -ForegroundColor Magenta
    $confirm = Read-Host "Have you completed running Stage 2 hotfix? (Y/N)"
    if ($confirm -ne 'Y' -and $confirm -ne 'y') {
        Write-Host "Deployment aborted by user." -ForegroundColor Red
        exit 1
    }
}

# ----------------------------------------------------------------------------
# STAGE 3: SEQUENTIAL EXECUTION OF CANONICAL MIGRATIONS
# ----------------------------------------------------------------------------
Write-Host "`n>>> STAGE 3: Applying Canonical Migrations via Supabase CLI..." -ForegroundColor Yellow
Write-Host "Running: supabase migration up --project-ref $ProjectRef" -ForegroundColor Gray
supabase migration up --project-ref $ProjectRef
Write-Host "✓ Canonical migrations applied successfully." -ForegroundColor Green

# ----------------------------------------------------------------------------
# STAGE 4: POST-MIGRATION DATA BACKFILL
# ----------------------------------------------------------------------------
Write-Host "`n>>> STAGE 4: Post-Migration Data Backfill & Normalization..." -ForegroundColor Yellow
$backfillScript = Join-Path $PSScriptRoot "02_post_migration_data_backfill.sql"

if ($DbUrl) {
    Write-Host "Executing 02_post_migration_data_backfill.sql via psql..." -ForegroundColor Gray
    psql "$DbUrl" -f $backfillScript
    Write-Host "✓ Post-migration data backfill executed." -ForegroundColor Green
} else {
    Write-Host "ACTION REQUIRED: Run the contents of:" -ForegroundColor Magenta
    Write-Host "  $backfillScript" -ForegroundColor White
    Write-Host "in your Supabase Dashboard SQL Editor (or pass -DbUrl to this script)." -ForegroundColor Magenta
    $confirm = Read-Host "Have you completed running Stage 4 backfill? (Y/N)"
    if ($confirm -ne 'Y' -and $confirm -ne 'y') {
        Write-Host "Deployment aborted by user." -ForegroundColor Red
        exit 1
    }
}

# ----------------------------------------------------------------------------
# STAGE 5: POST-DEPLOYMENT VERIFICATION QUERIES
# ----------------------------------------------------------------------------
Write-Host "`n>>> STAGE 5: Running Verification & Health-Check Queries..." -ForegroundColor Yellow
$verifyScript = Join-Path $PSScriptRoot "03_production_verification_queries.sql"

if ($DbUrl) {
    Write-Host "Executing 03_production_verification_queries.sql via psql..." -ForegroundColor Gray
    psql "$DbUrl" -f $verifyScript
} else {
    Write-Host "Execute the verification queries in:" -ForegroundColor Cyan
    Write-Host "  $verifyScript" -ForegroundColor White
    Write-Host "in your Supabase Dashboard SQL Editor to assert all 38 tables, RLS, and functions." -ForegroundColor Cyan
}

Write-Host "`n======================================================================" -ForegroundColor Green
Write-Host " DEPLOYMENT PIPELINE EXECUTION COMPLETED" -ForegroundColor Green
Write-Host "======================================================================" -ForegroundColor Green

