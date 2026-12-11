const fs = require('fs');
const files = [
  'supabase/migrations/20261103000001_phase1_critical_security_remediation.sql',
  'supabase/migrations/20261103000002_phase2_complete_fintech_architecture.sql',
  'supabase/migrations/20261103000003_phase3_cross_platform_complete_features.sql',
  'supabase/migrations/20261103000004_enterprise_admin_and_financial_adjustments.sql'
];

for (const f of files) {
  const content = fs.readFileSync(f, 'utf8');
  const matches = content.matchAll(/CREATE POLICY\s+"([^"]+)"\s+ON\s+(?:public|storage)\.([a-zA-Z0-9_]+)/g);
  for (const m of matches) {
    const policyName = m[1];
    const tableName = m[2];
    const idx = m.index;
    const prevText = content.substring(Math.max(0, idx - 400), idx);
    const hasDrop = prevText.includes(`DROP POLICY IF EXISTS "${policyName}"`);
    if (!hasDrop) {
      console.log(`${f} -> ${tableName} : "${policyName}"`);
    }
  }
}
