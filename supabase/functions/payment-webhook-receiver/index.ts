// Supabase Edge Function: payment-webhook-receiver
import { serve } from "https://deno.land/std@0.168.0/http/server.ts"
import { createClient } from "https://esm.sh/@supabase/supabase-js@2"

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-razorpay-signature',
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
    const signature = req.headers.get('x-razorpay-signature')
    const webhookSecret = Deno.env.get('RAZORPAY_WEBHOOK_SECRET') ?? ''

    if (!signature || !webhookSecret) {
      return new Response(JSON.stringify({ error: 'Missing webhook signature or server secret' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    // Read raw text body for HMAC verification
    const rawBody = await req.text()
    const isValid = await constantTimeHmacVerify(webhookSecret, rawBody, signature)
    if (!isValid) {
      return new Response(JSON.stringify({ error: 'Invalid webhook signature' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const payload = JSON.parse(rawBody)
    const eventType = payload.event
    const eventId = payload.id || `evt_${payload.created_at}_${Math.random().toString(36).substring(2, 7)}`

    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? ''
    const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
    const serviceClient = createClient(supabaseUrl, supabaseServiceKey)

    // 1. Acquire lease token
    const { data: leaseData, error: leaseError } = await serviceClient.rpc('claim_webhook_event_lease', {
      p_event_id: eventId,
      p_event_type: eventType,
      p_payload: payload,
      p_lease_duration_seconds: 60
    })

    if (leaseError || !leaseData) {
      throw new Error(`Lease acquisition error: ${leaseError?.message}`)
    }

    if (leaseData.action !== 'PROCESS') {
      return new Response(JSON.stringify({ message: 'Event ignored: duplicate or already active' }), {
        status: 200,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const leaseToken = leaseData.lease_token

    try {
      const entity = payload.payload?.payment?.entity || payload.payload?.refund?.entity || payload.payload?.settlement?.entity

      // 2. Dispatch events
      if (eventType === 'payment.captured') {
        const attemptId = entity.notes?.attempt_id
        if (attemptId) {
          const { data: attempt } = await serviceClient
            .from('payment_checkout_attempts')
            .select('reservation_token')
            .eq('id', attemptId)
            .single()

          if (attempt) {
            const { error: recordErr } = await serviceClient.rpc('record_verified_rent_payment', {
              p_attempt_id: attemptId,
              p_reservation_token: attempt.reservation_token,
              p_booking_id: entity.notes?.booking_id,
              p_invoice_id: entity.notes?.invoice_id,
              p_student_id: entity.notes?.student_id,
              p_amount_paise: entity.amount,
              p_currency: entity.currency,
              p_razorpay_payment_id: entity.id,
              p_razorpay_order_id: entity.order_id,
              p_razorpay_signature: signature,
              p_merchant_key_id: Deno.env.get('RAZORPAY_KEY_ID') ?? '',
              p_provider_payment_status: entity.status,
              p_method: entity.method || 'Razorpay Gateway'
            })

            if (recordErr) throw recordErr
          }
        }
      } else if (eventType === 'refund.processed') {
        const { error: refErr } = await serviceClient.rpc('record_confirmed_payment_refund', {
          p_razorpay_refund_id: entity.id,
          p_razorpay_payment_id: entity.payment_id,
          p_refund_amount_paise: entity.amount,
          p_currency: entity.currency,
          p_provider_status: entity.status,
          p_matching_refund_id: entity.notes?.refund_id || null
        })

        if (refErr) throw refErr
      } else if (eventType === 'refund.failed') {
        const { error: refErr } = await serviceClient.rpc('record_confirmed_payment_refund', {
          p_razorpay_refund_id: entity.id,
          p_razorpay_payment_id: entity.payment_id,
          p_refund_amount_paise: entity.amount,
          p_currency: entity.currency,
          p_provider_status: 'failed',
          p_matching_refund_id: entity.notes?.refund_id || null
        })

        if (refErr) throw refErr
      }

      // 3. Mark lease completed
      await serviceClient.rpc('complete_webhook_event_lease', {
        p_event_id: eventId,
        p_lease_token: leaseToken,
        p_status: 'Processed'
      })

      // Return HTTP 200 ONLY after durable DB transaction completion
      return new Response(JSON.stringify({ success: true, eventId }), {
        status: 200,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })

    } catch (procError: any) {
      // Mark Failed in DB and return HTTP 500 to signal Razorpay retry
      await serviceClient.rpc('complete_webhook_event_lease', {
        p_event_id: eventId,
        p_lease_token: leaseToken,
        p_status: 'Failed',
        p_error: procError.message
      })

      return new Response(JSON.stringify({ error: procError.message }), {
        status: 500,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

  } catch (err: any) {
    return new Response(JSON.stringify({ error: err.message }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })
  }
})
