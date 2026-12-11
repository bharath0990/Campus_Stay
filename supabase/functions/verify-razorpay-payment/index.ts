// Supabase Edge Function: verify-razorpay-payment
import { serve } from "https://deno.land/std@0.168.0/http/server.ts"
import { createClient } from "https://esm.sh/@supabase/supabase-js@2"

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

async function constantTimeHmacVerify(secret: string, message: string, hexSignature: string): Promise<boolean> {
  try {
    const encoder = new TextEncoder()
    const key = await crypto.subtle.importKey(
      'raw',
      encoder.encode(secret),
      { name: 'HMAC', hash: 'SHA-256' },
      false,
      ['verify']
    )
    const match = hexSignature.match(/.{1,2}/g)
    if (!match) return false
    const signatureBytes = new Uint8Array(match.map(byte => parseInt(byte, 16)))
    return await crypto.subtle.verify('HMAC', key, signatureBytes, encoder.encode(message))
  } catch {
    return false
  }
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

    const {
      attemptId,
      reservationToken,
      bookingId,
      invoiceId,
      razorpayOrderId,
      razorpayPaymentId,
      razorpaySignature
    } = await req.json()

    if (!attemptId || !reservationToken || !bookingId || !invoiceId || !razorpayOrderId || !razorpayPaymentId || !razorpaySignature) {
      return new Response(JSON.stringify({ error: 'Missing mandatory verification parameters' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    // 1. Constant-time cryptographic HMAC verification
    const razorpayKeySecret = Deno.env.get('RAZORPAY_KEY_SECRET') ?? ''
    const razorpayKeyId = Deno.env.get('RAZORPAY_KEY_ID') ?? ''

    const isValidSignature = await constantTimeHmacVerify(
      razorpayKeySecret,
      `${razorpayOrderId}|${razorpayPaymentId}`,
      razorpaySignature
    )

    if (!isValidSignature) {
      return new Response(JSON.stringify({ error: 'Cryptographic signature verification failed' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    // 2. Authoritative REST API call with Razorpay Gateway
    const basicAuth = btoa(`${razorpayKeyId}:${razorpayKeySecret}`)
    const rzpPayRes = await fetch(`https://api.razorpay.com/v1/payments/${razorpayPaymentId}`, {
      method: 'GET',
      headers: { 'Authorization': `Basic ${basicAuth}` }
    })

    if (!rzpPayRes.ok) {
      return new Response(JSON.stringify({ error: 'Payment does not exist or unauthorized under merchant credentials' }), {
        status: 502,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const paymentEntity = await rzpPayRes.json()

    // 3. Provider attributes validation
    if (paymentEntity.status !== 'captured') {
      return new Response(JSON.stringify({ error: `Provider payment status is ${paymentEntity.status}, expected captured` }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }
    if (paymentEntity.order_id !== razorpayOrderId) {
      return new Response(JSON.stringify({ error: 'Provider order ID mismatch' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }
    if (paymentEntity.currency !== 'INR') {
      return new Response(JSON.stringify({ error: 'Unsupported currency' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    // 4. Certified atomic database mutation
    const { data: recordRes, error: rpcError } = await serviceClient.rpc('record_verified_rent_payment', {
      p_attempt_id: attemptId,
      p_reservation_token: reservationToken,
      p_booking_id: bookingId,
      p_invoice_id: invoiceId,
      p_student_id: user.id,
      p_amount_paise: paymentEntity.amount,
      p_currency: paymentEntity.currency,
      p_razorpay_payment_id: razorpayPaymentId,
      p_razorpay_order_id: razorpayOrderId,
      p_razorpay_signature: razorpaySignature,
      p_merchant_key_id: razorpayKeyId,
      p_provider_payment_status: paymentEntity.status,
      p_method: paymentEntity.method || 'Razorpay Gateway'
    })

    if (rpcError) {
      return new Response(JSON.stringify({ error: rpcError.message }), {
        status: 409,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    return new Response(JSON.stringify({
      success: true,
      verified: true,
      paymentId: recordRes.payment_id,
      appliedPaise: recordRes.applied_paise,
      excessPaise: recordRes.excess_paise,
      bookingActivated: recordRes.booking_activated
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
