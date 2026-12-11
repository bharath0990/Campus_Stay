// Supabase Edge Function: process-refund
import { serve } from "https://deno.land/std@0.168.0/http/server.ts"
import { createClient } from "https://esm.sh/@supabase/supabase-js@2"

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  try {
    const authHeader = req.headers.get('Authorization')
    if (!authHeader) {
      return new Response(JSON.stringify({ error: 'Missing Authorization header' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? ''
    const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''

    const userClient = createClient(supabaseUrl, supabaseServiceKey, {
      global: { headers: { Authorization: authHeader } }
    })
    const { data: { user }, error: authError } = await userClient.auth.getUser()
    if (authError || !user) {
      return new Response(JSON.stringify({ error: 'Unauthorized Access' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const serviceClient = createClient(supabaseUrl, supabaseServiceKey)

    const { data: adminRole } = await serviceClient
      .from('admin_user_roles')
      .select('role')
      .eq('user_id', user.id)
      .single()

    if (!adminRole || !['super_admin', 'finance_admin'].includes(adminRole.role)) {
      return new Response(JSON.stringify({ error: 'Forbidden: Insufficient privileges' }), {
        status: 403,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const { paymentId, refundAmountPaise, reason, idempotencyKey } = await req.json()
    if (!paymentId || !refundAmountPaise || !reason || !idempotencyKey) {
      return new Response(JSON.stringify({ error: 'Missing required parameters' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    if (!Number.isInteger(refundAmountPaise) || refundAmountPaise <= 0) {
      return new Response(JSON.stringify({ error: 'refundAmountPaise must be a positive integer' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    // 1. Authorize refund and reserve balance
    const { data: authResult, error: reqError } = await serviceClient.rpc('request_payment_refund', {
      p_idempotency_key: idempotencyKey,
      p_payment_id: paymentId,
      p_refund_amount_paise: refundAmountPaise,
      p_reason: reason,
      p_admin_user_id: user.id
    })

    if (reqError || !authResult?.success) {
      return new Response(JSON.stringify({ error: reqError?.message || 'Refund authorization failed' }), {
        status: 409,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const refundId = authResult.refund_id

    // 2. Claim durable dispatch lease
    const { data: claimResult, error: claimError } = await serviceClient.rpc('claim_refund_for_provider_dispatch', {
      p_refund_id: refundId,
      p_lease_seconds: 60
    })

    if (claimError || !claimResult?.success) {
      if (claimResult?.reason === 'PENDING_RECONCILIATION_REQUIRED') {
        return new Response(JSON.stringify({ 
          error: 'Refund dispatch attempted previously; reconciliation required before any retry',
          status: 'Dispatch_Pending_Reconciliation',
          refundId 
        }), {
          status: 409,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' }
        })
      }
      return new Response(JSON.stringify({ error: 'Dispatch in progress by concurrent worker' }), {
        status: 409,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const leaseToken = claimResult.lease_token

    const { data: paymentRecord } = await serviceClient
      .from('payments')
      .select('razorpay_id')
      .eq('id', paymentId)
      .single()

    const razorpayKeyId = Deno.env.get('RAZORPAY_KEY_ID') ?? ''
    const razorpayKeySecret = Deno.env.get('RAZORPAY_KEY_SECRET') ?? ''
    const basicAuth = btoa(`${razorpayKeyId}:${razorpayKeySecret}`)

    // 3. Pre-dispatch check: Query provider refund list
    const listRes = await fetch(`https://api.razorpay.com/v1/payments/${paymentRecord.razorpay_id}/refunds`, {
      method: 'GET',
      headers: { 'Authorization': `Basic ${basicAuth}` }
    })

    if (listRes.ok) {
      const listData = await listRes.json()
      const existingRzpRefund = (listData.items || []).find((r: any) => r.notes?.refund_id === refundId || r.notes?.idempotency_key === idempotencyKey)
      if (existingRzpRefund) {
        await serviceClient.rpc('mark_refund_submitted_to_provider', {
          p_refund_id: refundId,
          p_lease_token: leaseToken,
          p_razorpay_refund_id: existingRzpRefund.id,
          p_provider_status: existingRzpRefund.status
        })

        return new Response(JSON.stringify({
          success: true,
          refundId,
          razorpayRefundId: existingRzpRefund.id,
          status: 'Submitted_To_Provider'
        }), {
          status: 200,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' }
        })
      }
    }

    // 4. Dispatch refund request to Razorpay
    let rzpPostRes: Response
    try {
      rzpPostRes = await fetch(`https://api.razorpay.com/v1/payments/${paymentRecord.razorpay_id}/refund`, {
        method: 'POST',
        headers: {
          'Authorization': `Basic ${basicAuth}`,
          'Content-Type': 'application/json'
        },
        body: JSON.stringify({
          amount: refundAmountPaise,
          notes: {
            idempotency_key: idempotencyKey,
            refund_id: refundId,
            authorized_by: user.id,
            reason
          }
        })
      })
    } catch (networkErr: any) {
      await serviceClient.rpc('mark_refund_dispatch_uncertain', {
        p_refund_id: refundId,
        p_lease_token: leaseToken,
        p_error_description: `Network timeout on POST: ${networkErr.message}`
      })
      throw networkErr
    }

    if (!rzpPostRes.ok) {
      const errData = await rzpPostRes.json()
      await serviceClient.rpc('mark_refund_dispatch_uncertain', {
        p_refund_id: refundId,
        p_lease_token: leaseToken,
        p_error_description: errData.error?.description || 'Gateway error'
      })
      return new Response(JSON.stringify({ error: errData.error?.description || 'Razorpay refund API call rejected' }), {
        status: 502,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const rzpData = await rzpPostRes.json()

    // 5. Mark Submitted_To_Provider
    await serviceClient.rpc('mark_refund_submitted_to_provider', {
      p_refund_id: refundId,
      p_lease_token: leaseToken,
      p_razorpay_refund_id: rzpData.id,
      p_provider_status: rzpData.status
    })

    return new Response(JSON.stringify({
      success: true,
      refundId,
      razorpayRefundId: rzpData.id,
      status: 'Submitted_To_Provider',
      amountPaise: refundAmountPaise
    }), {
      status: 200,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })

  } catch (err: any) {
    return new Response(JSON.stringify({ error: err.message }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })
  }
})
