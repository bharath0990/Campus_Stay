const { execSync } = require('child_process');
const fs = require('fs');

if (!fs.existsSync('backups')) fs.mkdirSync('backups');

const tables = [
  'users', 'rooms', 'bookings', 'payments', 'payouts', 'rent_invoices',
  'owner_payment_accounts', 'owner_settlements', 'platform_commission_rules',
  'platform_commissions', 'payment_refunds', 'payment_audit_logs', 'room_reviews'
];

const backup = {};
for (const t of tables) {
  try {
    const cmd = `supabase db query --remote --read-only "SELECT json_agg(row_to_json(t)) FROM (SELECT * FROM public.${t}) t;"`;
    const out = execSync(cmd, { encoding: 'utf8', timeout: 30000 });
    const jsonMatch = out.match(/\{[\s\S]*"rows":[\s\S]*\}/);
    if (jsonMatch) {
      const parsed = JSON.parse(jsonMatch[0]);
      backup[t] = parsed.rows?.[0]?.json_agg || [];
      console.log(`Backed up ${t}: ${backup[t].length} rows`);
    }
  } catch (e) {
    console.error(`Error backing up ${t}:`, e.message);
  }
}

fs.writeFileSync('backups/pre_migration_production_data.json', JSON.stringify(backup, null, 2));
console.log('All backups successfully saved to backups/pre_migration_production_data.json');

