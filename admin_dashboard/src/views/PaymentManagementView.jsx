import React, { useState, useEffect } from 'react';
import { supabase } from '../App';

export default function PaymentManagementView() {
  const [activeSubTab, setActiveSubTab] = useState('overview'); // 'overview' | 'settlements' | 'commission' | 'refunds' | 'disputes'
  const [loading, setLoading] = useState(true);

  // Ledger state
  const [payments, setPayments] = useState([]);
  const [settlements, setSettlements] = useState([]);
  const [commissionRules, setCommissionRules] = useState([]);
  const [commissions, setCommissions] = useState([]);
  const [refunds, setRefunds] = useState([]);
  const [disputes, setDisputes] = useState([]);
  const [ownerAccounts, setOwnerAccounts] = useState([]);
  const [reconciliationJobs, setReconciliationJobs] = useState([]);
  const [ledgerEntries, setLedgerEntries] = useState([]);

  // Stats
  const [stats, setStats] = useState({
    totalCollected: 0,
    successfulCount: 0,
    failedCount: 0,
    pendingCount: 0,
    refundedTotal: 0,
    platformRevenue: 0,
    settledTotal: 0,
    pendingSettlementTotal: 0
  });

  // Modal states
  const [showRefundModal, setShowRefundModal] = useState(false);
  const [selectedPaymentForRefund, setSelectedPaymentForRefund] = useState(null);
  const [refundAmount, setRefundAmount] = useState('');
  const [refundReason, setRefundReason] = useState('Student Cancellation Request');
  const [isProcessingRefund, setIsProcessingRefund] = useState(false);

  // Commission Rule Edit state
  const [editRate, setEditRate] = useState('5.00');
  const [editRuleType, setEditRuleType] = useState('percentage');
  const [isSavingRule, setIsSavingRule] = useState(false);

  // Settlement UTR modal state
  const [showSettlementModal, setShowSettlementModal] = useState(false);
  const [selectedSettlement, setSelectedSettlement] = useState(null);
  const [settlementUtr, setSettlementUtr] = useState('');
  const [isUpdatingSettlement, setIsUpdatingSettlement] = useState(false);

  useEffect(() => {
    fetchFinancialData();
  }, []);

  async function fetchFinancialData() {
    setLoading(true);
    try {
      // 1. Fetch Payments
      const { data: pData } = await supabase
        .from('payments')
        .select('*, bookings(owner_id, student_id, rent, rooms(title))')
        .order('created_at', { ascending: false });

      const allPayments = pData || [];
      setPayments(allPayments);

      // 2. Fetch Owner Settlements
      const { data: sData } = await supabase
        .from('owner_settlements')
        .select('*')
        .order('created_at', { ascending: false });
      const allSettlements = sData || [];
      setSettlements(allSettlements);

      // 3. Fetch Commission Rules & Commissions
      const { data: rData } = await supabase
        .from('platform_commission_rules')
        .select('*')
        .order('created_at', { ascending: false });
      if (rData && rData.length > 0) {
        setCommissionRules(rData);
        setEditRate(String(rData[0].rate));
        setEditRuleType(rData[0].commission_type);
      }

      const { data: cData } = await supabase
        .from('platform_commissions')
        .select('*')
        .order('created_at', { ascending: false });
      const allCommissions = cData || [];
      setCommissions(allCommissions);

      // 4. Fetch Refunds
      const { data: refData } = await supabase
        .from('payment_refunds')
        .select('*')
        .order('created_at', { ascending: false });
      setRefunds(refData || []);

      // 5. Fetch Owner Accounts
      const { data: accData } = await supabase
        .from('owner_payment_accounts')
        .select('*');
      setOwnerAccounts(accData || []);

      // 6. Fetch Disputes from complaints
      const { data: compData } = await supabase
        .from('complaints')
        .select('*')
        .order('created_at', { ascending: false });
      setDisputes(compData || []);

      // 7. Fetch Reconciliation Queue & Financial Ledger
      try {
        const { data: recData } = await supabase
          .from('payment_reconciliation_jobs')
          .select('*')
          .order('created_at', { ascending: false })
          .limit(20);
        setReconciliationJobs(recData || []);
      } catch (err) {
        console.warn("Reconciliation jobs fetch:", err);
      }

      try {
        const { data: fleData } = await supabase
          .from('financial_ledger_entries')
          .select('*')
          .order('created_at', { ascending: false })
          .limit(30);
        setLedgerEntries(fleData || []);
      } catch (err) {
        console.warn("Financial ledger entries fetch:", err);
      }

      // Calculate aggregated metrics
      let totalCollected = 0;
      let successfulCount = 0;
      let failedCount = 0;
      let pendingCount = 0;

      allPayments.forEach(p => {
        if (p.status === 'Successful') {
          successfulCount++;
          totalCollected += (p.amount || 0);
        } else if (p.status === 'Failed') {
          failedCount++;
        } else {
          pendingCount++;
        }
      });

      let platformRevenue = 0;
      allCommissions.forEach(c => {
        if (c.status === 'Collected') {
          platformRevenue += (c.net_commission_paise ? c.net_commission_paise / 100 : (c.commission_amount_paise || 0) / 100);
        }
      });

      let settledTotal = 0;
      let pendingSettlementTotal = 0;
      allSettlements.forEach(s => {
        const net = s.net_payable_paise ? s.net_payable_paise / 100 : 0;
        if (s.status === 'Completed') {
          settledTotal += net;
        } else if (s.status === 'Pending' || s.status === 'Processing') {
          pendingSettlementTotal += net;
        }
      });

      let refundedTotal = 0;
      (refData || []).forEach(r => {
        refundedTotal += (r.refund_amount_paise ? r.refund_amount_paise / 100 : 0);
      });

      setStats({
        totalCollected,
        successfulCount,
        failedCount,
        pendingCount,
        refundedTotal,
        platformRevenue,
        settledTotal,
        pendingSettlementTotal
      });

    } catch (err) {
      console.error("Error fetching financial data:", err);
    } finally {
      setLoading(false);
    }
  }

  // Handle Save Commission Rule
  async function handleSaveCommissionRule(e) {
    e.preventDefault();
    setIsSavingRule(true);
    try {
      const numRate = parseFloat(editRate);
      if (isNaN(numRate) || numRate < 0) {
        alert("Please enter a valid positive rate");
        return;
      }

      if (commissionRules.length > 0) {
        await supabase
          .from('platform_commission_rules')
          .update({
            rate: numRate,
            commission_type: editRuleType,
            updated_at: new Date().toISOString()
          })
          .eq('id', commissionRules[0].id);
      } else {
        await supabase
          .from('platform_commission_rules')
          .insert({
            rule_name: `Platform Commission (${numRate}%)`,
            rate: numRate,
            commission_type: editRuleType,
            is_active: true
          });
      }

      alert("Platform commission rule updated successfully!");
      fetchFinancialData();
    } catch (err) {
      alert("Error updating commission rule: " + err.message);
    } finally {
      setIsSavingRule(false);
    }
  }

  // Handle Refund Process
  async function handleExecuteRefund(e) {
    e.preventDefault();
    if (!selectedPaymentForRefund) return;
    setIsProcessingRefund(true);

    try {
      const amt = parseFloat(refundAmount);
      if (isNaN(amt) || amt <= 0 || amt > (selectedPaymentForRefund.amount || 0)) {
        alert("Invalid refund amount. Must be between ₹1 and ₹" + selectedPaymentForRefund.amount);
        return;
      }

      const refundAmountPaise = Math.round(amt * 100);
      const idempotencyKey = `adm_rfd_${selectedPaymentForRefund.id.substring(0, 8)}_${Date.now()}`;

      const res = await supabase.functions.invoke('process-refund', {
        body: {
          paymentId: selectedPaymentForRefund.id,
          refundAmountPaise,
          reason: refundReason,
          idempotencyKey
        }
      });

      if (res.data?.success) {
        alert(`✅ Refund of ₹${amt} initiated successfully! Reference: ${res.data.refundId}`);
        setShowRefundModal(false);
        setSelectedPaymentForRefund(null);
        fetchFinancialData();
      } else {
        alert("Refund processing failed: " + (res.data?.error || res.error?.message || "Unknown error"));
      }
    } catch (err) {
      alert("Error processing refund: " + err.message);
    } finally {
      setIsProcessingRefund(false);
    }
  }

  // Handle Mark Settlement Settled with UTR
  async function handleUpdateSettlementUtr(e) {
    e.preventDefault();
    if (!selectedSettlement) return;
    setIsUpdatingSettlement(true);

    try {
      const { error } = await supabase
        .from('owner_settlements')
        .update({
          status: 'Completed',
          bank_utr: settlementUtr.trim(),
          settled_at: new Date().toISOString()
        })
        .eq('id', selectedSettlement.id);

      if (error) throw error;

      alert(`✅ Settlement ${selectedSettlement.settlement_number} marked as Completed with Bank UTR: ${settlementUtr}`);
      setShowSettlementModal(false);
      setSelectedSettlement(null);
      setSettlementUtr('');
      fetchFinancialData();
    } catch (err) {
      alert("Error updating settlement: " + err.message);
    } finally {
      setIsUpdatingSettlement(false);
    }
  }

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '24px' }}>
      {/* Top Header & Sub-Navigation */}
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '16px' }}>
        <div>
          <h2 style={{ fontSize: '24px', fontWeight: '700', color: 'var(--text-primary)' }}>
            💳 Payment & Settlement Management
          </h2>
          <p style={{ fontSize: '13px', color: 'var(--text-muted)' }}>
            Real-time rent collections, owner bank settlements, platform commissions, and refunds.
          </p>
        </div>

        <button 
          onClick={fetchFinancialData} 
          className="secondary"
          style={{ display: 'flex', alignItems: 'center', gap: '8px', padding: '10px 16px' }}
        >
          🔄 Refresh Ledger
        </button>
      </div>

      {/* Sub Tabs Pill Navigation */}
      <div style={{ display: 'flex', gap: '8px', borderBottom: '1px solid var(--border-glass)', paddingBottom: '12px', flexWrap: 'wrap' }}>
        <button 
          className={activeSubTab === 'overview' ? '' : 'secondary'}
          onClick={() => setActiveSubTab('overview')}
          style={{ padding: '8px 18px', fontSize: '13px' }}
        >
          📊 Financial Overview
        </button>
        <button 
          className={activeSubTab === 'settlements' ? '' : 'secondary'}
          onClick={() => setActiveSubTab('settlements')}
          style={{ padding: '8px 18px', fontSize: '13px' }}
        >
          🏦 Owner Settlements ({settlements.length})
        </button>
        <button 
          className={activeSubTab === 'commission' ? '' : 'secondary'}
          onClick={() => setActiveSubTab('commission')}
          style={{ padding: '8px 18px', fontSize: '13px' }}
        >
          ⚙️ Commission Rules & Earnings
        </button>
        <button 
          className={activeSubTab === 'refunds' ? '' : 'secondary'}
          onClick={() => setActiveSubTab('refunds')}
          style={{ padding: '8px 18px', fontSize: '13px' }}
        >
          ↩️ Refund Management ({refunds.length})
        </button>
        <button 
          className={activeSubTab === 'disputes' ? '' : 'secondary'}
          onClick={() => setActiveSubTab('disputes')}
          style={{ padding: '8px 18px', fontSize: '13px' }}
        >
          ⚠️ Dispute Resolution ({disputes.length})
        </button>
        <button 
          className={activeSubTab === 'reconciliation' ? '' : 'secondary'}
          onClick={() => setActiveSubTab('reconciliation')}
          style={{ padding: '8px 18px', fontSize: '13px' }}
        >
          ⚖️ Reconciliation & Ledger ({reconciliationJobs.length})
        </button>
      </div>

      {loading ? (
        <div className="glass" style={{ padding: '40px', textAlign: 'center' }}>
          <p style={{ color: 'var(--text-muted)' }}>Loading financial ledger records...</p>
        </div>
      ) : (
        <>
          {/* ========================================================= */}
          {/* A. FINANCIAL OVERVIEW TAB */}
          {/* ========================================================= */}
          {activeSubTab === 'overview' && (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '24px' }}>
              {/* Stat Cards Grid */}
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(220px, 1fr))', gap: '16px' }}>
                <div className="glass" style={{ padding: '20px' }}>
                  <span style={{ fontSize: '12px', color: 'var(--text-muted)', fontWeight: '600' }}>TOTAL GMV COLLECTED</span>
                  <h3 style={{ fontSize: '26px', fontWeight: '800', color: 'var(--text-primary)', marginTop: '6px' }}>
                    ₹{stats.totalCollected.toLocaleString('en-IN')}
                  </h3>
                  <span style={{ fontSize: '11px', color: 'var(--accent)' }}>● {stats.successfulCount} Successful Payments</span>
                </div>

                <div className="glass" style={{ padding: '20px' }}>
                  <span style={{ fontSize: '12px', color: 'var(--text-muted)', fontWeight: '600' }}>PLATFORM COMMISSION (5%)</span>
                  <h3 style={{ fontSize: '26px', fontWeight: '800', color: 'var(--primary)', marginTop: '6px' }}>
                    ₹{stats.platformRevenue.toLocaleString('en-IN')}
                  </h3>
                  <span style={{ fontSize: '11px', color: 'var(--text-muted)' }}>Net platform income</span>
                </div>

                <div className="glass" style={{ padding: '20px' }}>
                  <span style={{ fontSize: '12px', color: 'var(--text-muted)', fontWeight: '600' }}>SETTLED TO OWNERS</span>
                  <h3 style={{ fontSize: '26px', fontWeight: '800', color: 'var(--accent)', marginTop: '6px' }}>
                    ₹{stats.settledTotal.toLocaleString('en-IN')}
                  </h3>
                  <span style={{ fontSize: '11px', color: 'var(--text-muted)' }}>Direct bank payouts</span>
                </div>

                <div className="glass" style={{ padding: '20px' }}>
                  <span style={{ fontSize: '12px', color: 'var(--text-muted)', fontWeight: '600' }}>PENDING SETTLEMENTS</span>
                  <h3 style={{ fontSize: '26px', fontWeight: '800', color: 'var(--warning)', marginTop: '6px' }}>
                    ₹{stats.pendingSettlementTotal.toLocaleString('en-IN')}
                  </h3>
                  <span style={{ fontSize: '11px', color: 'var(--warning)' }}>Awaiting bank clearance</span>
                </div>
              </div>

              {/* Recent Payment Transactions Table */}
              <div className="glass" style={{ padding: '24px' }}>
                <h3 style={{ fontSize: '18px', fontWeight: '700', marginBottom: '16px' }}>Recent Student Rent Payments</h3>
                <div style={{ overflowX: 'auto' }}>
                  <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '13px' }}>
                    <thead>
                      <tr style={{ borderBottom: '1px solid var(--border-glass)', textAlign: 'left', color: 'var(--text-muted)' }}>
                        <th style={{ padding: '12px 8px' }}>TXN ID</th>
                        <th style={{ padding: '12px 8px' }}>Room</th>
                        <th style={{ padding: '12px 8px' }}>Amount</th>
                        <th style={{ padding: '12px 8px' }}>Method</th>
                        <th style={{ padding: '12px 8px' }}>Status</th>
                        <th style={{ padding: '12px 8px' }}>Date</th>
                        <th style={{ padding: '12px 8px' }}>Actions</th>
                      </tr>
                    </thead>
                    <tbody>
                      {payments.length === 0 ? (
                        <tr><td colSpan="7" style={{ padding: '20px', textAlign: 'center', color: 'var(--text-muted)' }}>No payment transactions logged.</td></tr>
                      ) : (
                        payments.slice(0, 10).map(p => (
                          <tr key={p.id} style={{ borderBottom: '1px solid var(--border-glass)' }}>
                            <td style={{ padding: '12px 8px', fontFamily: 'monospace', fontWeight: '600' }}>
                              {p.razorpay_id || p.id.substring(0, 8)}
                            </td>
                            <td style={{ padding: '12px 8px' }}>{p.bookings?.rooms?.title || 'Accommodation'}</td>
                            <td style={{ padding: '12px 8px', fontWeight: '700', color: 'var(--text-primary)' }}>
                              ₹{(p.amount || 0).toLocaleString('en-IN')}
                            </td>
                            <td style={{ padding: '12px 8px' }}>{p.method || 'Razorpay'}</td>
                            <td style={{ padding: '12px 8px' }}>
                              <span style={{
                                padding: '4px 8px',
                                borderRadius: '4px',
                                fontSize: '11px',
                                fontWeight: '700',
                                background: p.status === 'Successful' ? 'rgba(16, 185, 129, 0.12)' : (p.status === 'Refunded' ? 'rgba(239, 68, 68, 0.12)' : 'rgba(245, 158, 11, 0.12)'),
                                color: p.status === 'Successful' ? 'var(--accent)' : (p.status === 'Refunded' ? 'var(--danger)' : 'var(--warning)')
                              }}>
                                {p.status}
                              </span>
                            </td>
                            <td style={{ padding: '12px 8px', color: 'var(--text-muted)' }}>
                              {new Date(p.created_at).toLocaleDateString()}
                            </td>
                            <td style={{ padding: '12px 8px' }}>
                              {p.status === 'Successful' && (
                                <button
                                  className="secondary"
                                  onClick={() => {
                                    setSelectedPaymentForRefund(p);
                                    setRefundAmount(String(p.amount));
                                    setShowRefundModal(true);
                                  }}
                                  style={{ padding: '4px 10px', fontSize: '11px' }}
                                >
                                  Refund
                                </button>
                              )}
                            </td>
                          </tr>
                        ))
                      )}
                    </tbody>
                  </table>
                </div>
              </div>
            </div>
          )}

          {/* ========================================================= */}
          {/* B. OWNER SETTLEMENTS TAB */}
          {/* ========================================================= */}
          {activeSubTab === 'settlements' && (
            <div className="glass" style={{ padding: '24px' }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '16px' }}>
                <div>
                  <h3 style={{ fontSize: '18px', fontWeight: '700' }}>Hostel Owner Bank Settlements</h3>
                  <p style={{ fontSize: '12px', color: 'var(--text-muted)' }}>
                    Disbursals from collected student rent to linked owner bank accounts.
                  </p>
                </div>
              </div>

              <div style={{ overflowX: 'auto' }}>
                <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '13px' }}>
                  <thead>
                    <tr style={{ borderBottom: '1px solid var(--border-glass)', textAlign: 'left', color: 'var(--text-muted)' }}>
                      <th style={{ padding: '12px 8px' }}>Settlement No</th>
                      <th style={{ padding: '12px 8px' }}>Owner ID</th>
                      <th style={{ padding: '12px 8px' }}>Gross Collected</th>
                      <th style={{ padding: '12px 8px' }}>Platform Fee</th>
                      <th style={{ padding: '12px 8px' }}>Net Disbursable</th>
                      <th style={{ padding: '12px 8px' }}>Status</th>
                      <th style={{ padding: '12px 8px' }}>Bank UTR</th>
                      <th style={{ padding: '12px 8px' }}>Action</th>
                    </tr>
                  </thead>
                  <tbody>
                    {settlements.length === 0 ? (
                      <tr><td colSpan="8" style={{ padding: '24px', textAlign: 'center', color: 'var(--text-muted)' }}>No settlement records found.</td></tr>
                    ) : (
                      settlements.map(s => {
                        const isCompleted = s.status === 'Completed';
                        return (
                          <tr key={s.id} style={{ borderBottom: '1px solid var(--border-glass)' }}>
                            <td style={{ padding: '12px 8px', fontFamily: 'monospace', fontWeight: '600' }}>
                              {s.settlement_number}
                            </td>
                            <td style={{ padding: '12px 8px', color: 'var(--text-muted)' }}>
                              {s.owner_id ? s.owner_id.substring(0, 8) + '...' : 'Owner'}
                            </td>
                            <td style={{ padding: '12px 8px' }}>
                              ₹{(s.gross_amount_paise / 100).toLocaleString('en-IN')}
                            </td>
                            <td style={{ padding: '12px 8px', color: 'var(--primary)' }}>
                              -₹{(s.commission_amount_paise / 100).toLocaleString('en-IN')}
                            </td>
                            <td style={{ padding: '12px 8px', fontWeight: '700', color: 'var(--accent)' }}>
                              ₹{(s.net_payable_paise / 100).toLocaleString('en-IN')}
                            </td>
                            <td style={{ padding: '12px 8px' }}>
                              <span style={{
                                padding: '4px 8px',
                                borderRadius: '4px',
                                fontSize: '11px',
                                fontWeight: '700',
                                background: isCompleted ? 'rgba(16, 185, 129, 0.12)' : 'rgba(245, 158, 11, 0.12)',
                                color: isCompleted ? 'var(--accent)' : 'var(--warning)'
                              }}>
                                {s.status}
                              </span>
                            </td>
                            <td style={{ padding: '12px 8px', fontFamily: 'monospace', fontSize: '12px' }}>
                              {s.bank_utr || '—'}
                            </td>
                            <td style={{ padding: '12px 8px' }}>
                              {!isCompleted && (
                                <button
                                  className="secondary"
                                  onClick={() => {
                                    setSelectedSettlement(s);
                                    setSettlementUtr(`UTR_${Date.now()}`);
                                    setShowSettlementModal(true);
                                  }}
                                  style={{ padding: '4px 10px', fontSize: '11px' }}
                                >
                                  Update UTR
                                </button>
                              )}
                            </td>
                          </tr>
                        );
                      })
                    )}
                  </tbody>
                </table>
              </div>
            </div>
          )}

          {/* ========================================================= */}
          {/* C. COMMISSION MANAGEMENT TAB */}
          {/* ========================================================= */}
          {activeSubTab === 'commission' && (
            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(320px, 1fr))', gap: '24px' }}>
              {/* Configuration Form */}
              <div className="glass" style={{ padding: '24px' }}>
                <h3 style={{ fontSize: '18px', fontWeight: '700', marginBottom: '8px' }}>Configure Platform Commission</h3>
                <p style={{ fontSize: '12px', color: 'var(--text-muted)', marginBottom: '20px' }}>
                  Commission is calculated and deducted on each rent payment transaction before owner settlement.
                </p>

                <form onSubmit={handleSaveCommissionRule} style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
                  <div>
                    <label style={{ fontSize: '13px', fontWeight: '600', display: 'block', marginBottom: '6px' }}>
                      Commission Structure
                    </label>
                    <select
                      value={editRuleType}
                      onChange={(e) => setEditRuleType(e.target.value)}
                      style={{ width: '100%', padding: '10px', borderRadius: '8px', border: '1px solid var(--border-glass)' }}
                    >
                      <option value="percentage">Percentage Rate (%)</option>
                      <option value="fixed">Fixed Amount per Booking (₹)</option>
                    </select>
                  </div>

                  <div>
                    <label style={{ fontSize: '13px', fontWeight: '600', display: 'block', marginBottom: '6px' }}>
                      Commission Value {editRuleType === 'percentage' ? '(%)' : '(₹)'}
                    </label>
                    <input
                      type="number"
                      step="0.01"
                      min="0"
                      value={editRate}
                      onChange={(e) => setEditRate(e.target.value)}
                      required
                      style={{ width: '100%', padding: '10px', borderRadius: '8px', border: '1px solid var(--border-glass)' }}
                    />
                    <span style={{ fontSize: '11px', color: 'var(--text-muted)', marginTop: '4px', display: 'block' }}>
                      Example: On ₹8,000 rent, a 5% commission deducts ₹400 for CampusStay.
                    </span>
                  </div>

                  <button
                    type="submit"
                    disabled={isSavingRule}
                    style={{ padding: '12px', marginTop: '10px', fontWeight: '600' }}
                  >
                    {isSavingRule ? 'Updating Rules...' : 'Save Commission Configuration'}
                  </button>
                </form>
              </div>

              {/* Commission Earnings Summary */}
              <div className="glass" style={{ padding: '24px' }}>
                <h3 style={{ fontSize: '18px', fontWeight: '700', marginBottom: '16px' }}>Commission Ledger Summary</h3>
                <div style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', padding: '12px', background: 'rgba(99, 102, 241, 0.05)', borderRadius: '8px' }}>
                    <span style={{ fontSize: '13px', color: 'var(--text-muted)' }}>Total Commission Earned:</span>
                    <strong style={{ fontSize: '16px', color: 'var(--primary)' }}>₹{stats.platformRevenue.toLocaleString('en-IN')}</strong>
                  </div>
                  <div style={{ display: 'flex', justifyContent: 'space-between', padding: '12px', background: 'rgba(0,0,0,0.02)', borderRadius: '8px' }}>
                    <span style={{ fontSize: '13px', color: 'var(--text-muted)' }}>Transactions Processed:</span>
                    <strong>{commissions.length}</strong>
                  </div>
                  <div style={{ display: 'flex', justifyContent: 'space-between', padding: '12px', background: 'rgba(0,0,0,0.02)', borderRadius: '8px' }}>
                    <span style={{ fontSize: '13px', color: 'var(--text-muted)' }}>Active Rate:</span>
                    <strong style={{ color: 'var(--accent)' }}>{editRate}% Standard</strong>
                  </div>
                </div>
              </div>
            </div>
          )}

          {/* ========================================================= */}
          {/* D. REFUND MANAGEMENT TAB */}
          {/* ========================================================= */}
          {activeSubTab === 'refunds' && (
            <div className="glass" style={{ padding: '24px' }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '16px' }}>
                <div>
                  <h3 style={{ fontSize: '18px', fontWeight: '700' }}>Refunds & Reversals</h3>
                  <p style={{ fontSize: '12px', color: 'var(--text-muted)' }}>
                    Authorized customer refunds and automatic commission/settlement adjustments.
                  </p>
                </div>
              </div>

              <div style={{ overflowX: 'auto' }}>
                <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '13px' }}>
                  <thead>
                    <tr style={{ borderBottom: '1px solid var(--border-glass)', textAlign: 'left', color: 'var(--text-muted)' }}>
                      <th style={{ padding: '12px 8px' }}>Refund Ref</th>
                      <th style={{ padding: '12px 8px' }}>Refund Amount</th>
                      <th style={{ padding: '12px 8px' }}>Reason</th>
                      <th style={{ padding: '12px 8px' }}>Status</th>
                      <th style={{ padding: '12px 8px' }}>Date</th>
                    </tr>
                  </thead>
                  <tbody>
                    {refunds.length === 0 ? (
                      <tr><td colSpan="5" style={{ padding: '24px', textAlign: 'center', color: 'var(--text-muted)' }}>No refunds issued yet.</td></tr>
                    ) : (
                      refunds.map(r => (
                        <tr key={r.id} style={{ borderBottom: '1px solid var(--border-glass)' }}>
                          <td style={{ padding: '12px 8px', fontFamily: 'monospace', fontWeight: '600' }}>
                            {r.razorpay_refund_id || r.id.substring(0, 8)}
                          </td>
                          <td style={{ padding: '12px 8px', fontWeight: '700', color: 'var(--danger)' }}>
                            ₹{(r.refund_amount_paise / 100).toLocaleString('en-IN')}
                          </td>
                          <td style={{ padding: '12px 8px' }}>{r.reason}</td>
                          <td style={{ padding: '12px 8px' }}>
                            <span style={{
                              padding: '4px 8px',
                              borderRadius: '4px',
                              fontSize: '11px',
                              fontWeight: '700',
                              background: 'rgba(16, 185, 129, 0.12)',
                              color: 'var(--accent)'
                            }}>
                              {r.status}
                            </span>
                          </td>
                          <td style={{ padding: '12px 8px', color: 'var(--text-muted)' }}>
                            {new Date(r.created_at).toLocaleDateString()}
                          </td>
                        </tr>
                      ))
                    )}
                  </tbody>
                </table>
              </div>
            </div>
          )}

          {/* ========================================================= */}
          {/* F. RECONCILIATION & DOUBLE-ENTRY LEDGER TAB */}
          {/* ========================================================= */}
          {activeSubTab === 'reconciliation' && (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '24px' }}>
              {/* Reconciliation Jobs Queue */}
              <div className="glass" style={{ padding: '24px' }}>
                <h3 style={{ fontSize: '18px', fontWeight: '700', marginBottom: '8px' }}>
                  ⚖️ Asynchronous Reconciliation Jobs
                </h3>
                <p style={{ fontSize: '12px', color: 'var(--text-muted)', marginBottom: '16px' }}>
                  Automated background reconciliation for late captures, network timeout retries, and gateway discrepancy events.
                </p>

                {reconciliationJobs.length === 0 ? (
                  <p style={{ color: 'var(--accent)', fontSize: '13px' }}>
                    ✅ All payments and refunds are balanced. No reconciliation discrepancies pending.
                  </p>
                ) : (
                  <div style={{ overflowX: 'auto' }}>
                    <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '13px' }}>
                      <thead>
                        <tr style={{ borderBottom: '1px solid var(--border-glass)', textAlign: 'left', color: 'var(--text-muted)' }}>
                          <th style={{ padding: '8px' }}>Job ID</th>
                          <th style={{ padding: '8px' }}>Type</th>
                          <th style={{ padding: '8px' }}>Reference</th>
                          <th style={{ padding: '8px' }}>Status</th>
                          <th style={{ padding: '8px' }}>Attempts</th>
                          <th style={{ padding: '8px' }}>Logged At</th>
                        </tr>
                      </thead>
                      <tbody>
                        {reconciliationJobs.map(job => (
                          <tr key={job.id} style={{ borderBottom: '1px solid var(--border-glass)' }}>
                            <td style={{ padding: '10px 8px', fontFamily: 'monospace' }}>{job.id.substring(0, 8)}</td>
                            <td style={{ padding: '10px 8px', fontWeight: '600' }}>{job.job_type}</td>
                            <td style={{ padding: '10px 8px', fontFamily: 'monospace' }}>{job.reference_id}</td>
                            <td style={{ padding: '10px 8px' }}>
                              <span style={{
                                padding: '2px 8px', borderRadius: '4px', fontSize: '11px', fontWeight: '700',
                                background: job.status === 'Resolved' ? 'var(--accent)' : 'var(--warning)',
                                color: '#fff'
                              }}>{job.status}</span>
                            </td>
                            <td style={{ padding: '10px 8px' }}>{job.attempts || 0}</td>
                            <td style={{ padding: '10px 8px', color: 'var(--text-muted)' }}>{new Date(job.created_at).toLocaleString()}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>

              {/* Financial Double-Entry Audit Trail */}
              <div className="glass" style={{ padding: '24px' }}>
                <h3 style={{ fontSize: '18px', fontWeight: '700', marginBottom: '8px' }}>
                  📜 Double-Entry Financial Ledger Trail
                </h3>
                <p style={{ fontSize: '12px', color: 'var(--text-muted)', marginBottom: '16px' }}>
                  Immutable audit records tracking every debit and credit across clearing, platform revenue, and owner payable accounts.
                </p>

                {ledgerEntries.length === 0 ? (
                  <p style={{ color: 'var(--text-muted)', fontSize: '13px' }}>No ledger entries recorded yet.</p>
                ) : (
                  <div style={{ overflowX: 'auto' }}>
                    <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '12px' }}>
                      <thead>
                        <tr style={{ borderBottom: '1px solid var(--border-glass)', textAlign: 'left', color: 'var(--text-muted)' }}>
                          <th style={{ padding: '8px' }}>#</th>
                          <th style={{ padding: '8px' }}>Type</th>
                          <th style={{ padding: '8px' }}>Debit Account</th>
                          <th style={{ padding: '8px' }}>Credit Account</th>
                          <th style={{ padding: '8px' }}>Amount</th>
                          <th style={{ padding: '8px' }}>Description</th>
                          <th style={{ padding: '8px' }}>Timestamp</th>
                        </tr>
                      </thead>
                      <tbody>
                        {ledgerEntries.map((e, idx) => (
                          <tr key={e.id || idx} style={{ borderBottom: '1px solid var(--border-glass)' }}>
                            <td style={{ padding: '8px', color: 'var(--text-muted)' }}>{e.entry_number || idx + 1}</td>
                            <td style={{ padding: '8px', fontWeight: '600' }}>{e.transaction_type}</td>
                            <td style={{ padding: '8px', fontFamily: 'monospace', color: 'var(--primary)' }}>{e.debit_account}</td>
                            <td style={{ padding: '8px', fontFamily: 'monospace', color: 'var(--accent)' }}>{e.credit_account}</td>
                            <td style={{ padding: '8px', fontWeight: '700' }}>₹{(e.amount_paise / 100).toLocaleString('en-IN')}</td>
                            <td style={{ padding: '8px', color: 'var(--text-muted)' }}>{e.description}</td>
                            <td style={{ padding: '8px', color: 'var(--text-muted)' }}>{new Date(e.created_at).toLocaleTimeString()}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>
            </div>
          )}
        </>
      )}

      {/* Refund Modal */}
      {showRefundModal && selectedPaymentForRefund && (
        <div style={{
          position: 'fixed', top: 0, left: 0, width: '100%', height: '100%',
          background: 'rgba(0,0,0,0.5)', display: 'flex', alignItems: 'center', justifyContent: 'center', zIndex: 1000
        }}>
          <div className="glass" style={{ width: '420px', padding: '24px', background: '#fff', borderRadius: '16px' }}>
            <h3 style={{ fontSize: '18px', fontWeight: '700', marginBottom: '8px' }}>Process Payment Refund</h3>
            <p style={{ fontSize: '12px', color: 'var(--text-muted)', marginBottom: '16px' }}>
              Original Transaction: {selectedPaymentForRefund.razorpay_id} (₹{selectedPaymentForRefund.amount})
            </p>

            <form onSubmit={handleExecuteRefund} style={{ display: 'flex', flexDirection: 'column', gap: '14px' }}>
              <div>
                <label style={{ fontSize: '12px', fontWeight: '600' }}>Refund Amount (₹)</label>
                <input
                  type="number"
                  step="1"
                  max={selectedPaymentForRefund.amount}
                  value={refundAmount}
                  onChange={(e) => setRefundAmount(e.target.value)}
                  required
                  style={{ width: '100%', padding: '10px', borderRadius: '8px', border: '1px solid var(--border-glass)', marginTop: '4px' }}
                />
              </div>

              <div>
                <label style={{ fontSize: '12px', fontWeight: '600' }}>Refund Reason</label>
                <input
                  type="text"
                  value={refundReason}
                  onChange={(e) => setRefundReason(e.target.value)}
                  required
                  style={{ width: '100%', padding: '10px', borderRadius: '8px', border: '1px solid var(--border-glass)', marginTop: '4px' }}
                />
              </div>

              <div style={{ display: 'flex', gap: '10px', marginTop: '10px' }}>
                <button
                  type="button"
                  className="secondary"
                  onClick={() => setShowRefundModal(false)}
                  style={{ flex: 1, padding: '10px' }}
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={isProcessingRefund}
                  style={{ flex: 1, padding: '10px', background: 'var(--danger)', color: '#fff' }}
                >
                  {isProcessingRefund ? 'Processing...' : 'Confirm Refund'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Update Settlement UTR Modal */}
      {showSettlementModal && selectedSettlement && (
        <div style={{
          position: 'fixed', top: 0, left: 0, width: '100%', height: '100%',
          background: 'rgba(0,0,0,0.5)', display: 'flex', alignItems: 'center', justifyContent: 'center', zIndex: 1000
        }}>
          <div className="glass" style={{ width: '420px', padding: '24px', background: '#fff', borderRadius: '16px' }}>
            <h3 style={{ fontSize: '18px', fontWeight: '700', marginBottom: '8px' }}>Confirm Bank Settlement</h3>
            <p style={{ fontSize: '12px', color: 'var(--text-muted)', marginBottom: '16px' }}>
              Settlement #{selectedSettlement.settlement_number} (₹{selectedSettlement.net_payable_paise / 100})
            </p>

            <form onSubmit={handleUpdateSettlementUtr} style={{ display: 'flex', flexDirection: 'column', gap: '14px' }}>
              <div>
                <label style={{ fontSize: '12px', fontWeight: '600' }}>Bank UTR / Transaction Reference</label>
                <input
                  type="text"
                  value={settlementUtr}
                  onChange={(e) => setSettlementUtr(e.target.value)}
                  placeholder="e.g. UTR123456789"
                  required
                  style={{ width: '100%', padding: '10px', borderRadius: '8px', border: '1px solid var(--border-glass)', marginTop: '4px' }}
                />
              </div>

              <div style={{ display: 'flex', gap: '10px', marginTop: '10px' }}>
                <button
                  type="button"
                  className="secondary"
                  onClick={() => setShowSettlementModal(false)}
                  style={{ flex: 1, padding: '10px' }}
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={isUpdatingSettlement}
                  style={{ flex: 1, padding: '10px', background: 'var(--accent)', color: '#fff' }}
                >
                  {isUpdatingSettlement ? 'Updating...' : 'Mark Completed'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  );
}
