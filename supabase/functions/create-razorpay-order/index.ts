// Supabase Edge Function: create-razorpay-order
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
    const { bookingId, invoiceId } = await req.json()
    if (!bookingId && !invoiceId) {
      return new Response(JSON.stringify({ error: 'Missing bookingId or invoiceId' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    // 1. Authoritative invoice lookup
    let targetInvoiceId = invoiceId
    if (!targetInvoiceId) {
      const { data: inv } = await serviceClient
        .from('rent_invoices')
        .select('id')
        .eq('booking_id', bookingId)
        .neq('status', 'Paid')
        .order('created_at', { ascending: false })
        .limit(1)
        .maybeSingle()

      if (inv) {
        targetInvoiceId = inv.id
      } else {
        // Retrieve booking to generate standard invoice if none exists
        const { data: bkg } = await serviceClient
          .from('bookings')
          .select('id, student_id, owner_id, room_id, rent')
          .eq('id', bookingId)
          .single()

        if (bkg) {
          if (bkg.student_id !== user.id) {
            return new Response(
              JSON.stringify({ error: 'Forbidden: Only the booking student can create a payment order' }),
              { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
            )
          }
          const now = new Date()
          const billingMonth = now.toLocaleString('en-US', { month: 'long', year: 'numeric' })
          const invoiceNum = `INV-${now.getFullYear()}${String(now.getMonth() + 1).padStart(2, '0')}-${bookingId.substring(0, 5).toUpperCase()}`
          const rentPaise = Number(bkg.rent) * 100

          const { data: newInv, error: createInvErr } = await serviceClient
            .from('rent_invoices')
            .insert({
              invoice_number: invoiceNum,
              booking_id: bkg.id,
              student_id: bkg.student_id,
              owner_id: bkg.owner_id,
              room_id: bkg.room_id,
              billing_month: billingMonth,
              billing_period_start: new Date(now.getFullYear(), now.getMonth(), 1).toISOString().split('T')[0],
              billing_period_end: new Date(now.getFullYear(), now.getMonth() + 1, 0).toISOString().split('T')[0],
              due_date: new Date(now.getFullYear(), now.getMonth(), 10).toISOString().split('T')[0],
              base_rent_paise: rentPaise,
              total_payable_paise: rentPaise,
              status: 'Issued'
            })
            .select('id')
            .single()

          if (!createInvErr && newInv) {
            targetInvoiceId = newInv.id
          }
        }
      }
    }

    if (!targetInvoiceId) {
      return new Response(JSON.stringify({ error: 'No active rent invoice found for this booking' }), {
        status: 404,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const { data: invoice, error: invError } = await serviceClient
      .from('rent_invoices')
      .select('id, booking_id, student_id, total_payable_paise, amount_paid_paise, status')
      .eq('id', targetInvoiceId)
      .single()

    if (invError || !invoice) {
      return new Response(JSON.stringify({ error: 'Invoice not found' }), {
        status: 404,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const effectiveBookingId = bookingId || invoice.booking_id
    if (invoice.booking_id !== effectiveBookingId) {
      return new Response(JSON.stringify({ error: 'Invoice does not belong to booking' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    if (invoice.student_id !== user.id) {
      return new Response(JSON.stringify({ error: 'Forbidden: You cannot pay another student\'s rent' }), {
        status: 403,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const payablePaise = Number(invoice.total_payable_paise) - Number(invoice.amount_paid_paise || 0)
    if (payablePaise <= 0) {
      return new Response(JSON.stringify({ error: 'Invoice is already settled in full' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    // 2. Reserve balance in checkout attempts
    const { data: reservation, error: resError } = await serviceClient.rpc('create_payment_checkout_reservation', {
      p_booking_id: effectiveBookingId,
      p_invoice_id: targetInvoiceId,
      p_student_id: user.id,
      p_amount_paise: payablePaise,
      p_ttl_seconds: 900
    })

    if (resError || !reservation?.success) {
      return new Response(JSON.stringify({ error: resError?.message || 'Failed to reserve checkout balance' }), {
        status: 409,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const { attempt_id, reservation_token } = reservation

    // 3. Create Razorpay Order
    const razorpayKeyId = Deno.env.get('RAZORPAY_KEY_ID') ?? ''
    const razorpayKeySecret = Deno.env.get('RAZORPAY_KEY_SECRET') ?? ''
    if (!razorpayKeyId || !razorpayKeySecret) {
      throw new Error('Server Razorpay credentials missing')
    }

    const basicAuth = btoa(`${razorpayKeyId}:${razorpayKeySecret}`)
    const rzpRes = await fetch('https://api.razorpay.com/v1/orders', {
      method: 'POST',
      headers: {
        'Authorization': `Basic ${basicAuth}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({
        amount: payablePaise,
        currency: 'INR',
        receipt: `rcpt_${attempt_id.substring(0, 8)}`,
        notes: {
          attempt_id,
          booking_id: bookingId,
          invoice_id: invoiceId,
          student_id: user.id
        }
      })
    })

    if (!rzpRes.ok) {
      const errData = await rzpRes.json()
      return new Response(JSON.stringify({ error: errData.error?.description || 'Gateway order creation failed' }), {
        status: 502,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const orderData = await rzpRes.json()

    // 4. Attach order to checkout reservation
    const { data: attachRes, error: attachError } = await serviceClient.rpc('attach_order_to_checkout_reservation', {
      p_attempt_id: attempt_id,
      p_reservation_token: reservation_token,
      p_razorpay_order_id: orderData.id
    })

    if (attachError || !attachRes?.success) {
      return new Response(JSON.stringify({ error: attachRes?.error || 'Order attachment rejected' }), {
        status: 409,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    return new Response(JSON.stringify({
      success: true,
      attemptId: attempt_id,
      reservationToken: reservation_token,
      invoiceId: targetInvoiceId,
      bookingId: effectiveBookingId,
      orderId: orderData.id,
      amountPaise: payablePaise,
      currency: 'INR',
      keyId: razorpayKeyId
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
