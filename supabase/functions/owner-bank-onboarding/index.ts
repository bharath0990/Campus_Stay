// Supabase Edge Function: owner-bank-onboarding
// Secure bank account onboarding, IFSC validation, and linked account creation
import { serve } from "https://deno.land/std@0.168.0/http/server.ts"
import { createClient } from "https://esm.sh/@supabase/supabase-js@2"

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

async function sha256Hex(message: string): Promise<string> {
  const msgBuffer = new TextEncoder().encode(message)
  const hashBuffer = await crypto.subtle.digest('SHA-256', msgBuffer)
  const hashArray = Array.from(new Uint8Array(hashBuffer))
  return hashArray.map(b => b.toString(16).padStart(2, '0')).join('')
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  try {
    const authHeader = req.headers.get('Authorization')
    if (!authHeader) {
      return new Response(JSON.stringify({ error: 'Unauthorized: Missing Authorization header' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const supabaseService = createClient(
      Deno.env.get('SUPABASE_URL') ?? '',
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SUPABASE_ANON_KEY') ?? '',
      { global: { headers: { Authorization: authHeader } } }
    )

    // Authenticate user
    const { data: { user }, error: authError } = await supabaseService.auth.getUser()
    if (authError || !user) {
      return new Response(JSON.stringify({ error: 'Unauthorized Access' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const {
      accountHolderName,
      bankName,
      accountNumber,
      ifscCode,
      upiVpa
    } = await req.json()

    if (!accountHolderName || !bankName || !accountNumber || !ifscCode) {
      return new Response(JSON.stringify({ error: 'Missing required bank account fields' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    // Validate IFSC code format (4 letters, 0, 6 alphanumeric)
    const ifscRegex = /^[A-Z]{4}0[A-Z0-9]{6}$/i
    if (!ifscRegex.test(ifscCode.trim())) {
      return new Response(JSON.stringify({ error: 'Invalid IFSC code format (e.g., HDFC0001234)' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    // Validate Account Number (9 to 18 digits)
    const cleanAccount = accountNumber.toString().trim()
    if (!/^\d{9,18}$/.test(cleanAccount)) {
      return new Response(JSON.stringify({ error: 'Account number must be 9 to 18 numeric digits' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    const maskedNumber = `•••• •••• ${cleanAccount.slice(-4)}`
    const accountHash = await sha256Hex(cleanAccount)

    // Check if account is already registered for this owner
    const { data: existingAccount } = await supabaseService
      .from('owner_payment_accounts')
      .select('id, razorpay_account_id')
      .eq('owner_id', user.id)
      .maybeSingle()

    let razorpayAccountId = existingAccount?.razorpay_account_id

    // Check if Razorpay credentials exist to register Linked Account via Route
    const razorpayKeyId = Deno.env.get('RAZORPAY_KEY_ID')
    const razorpayKeySecret = Deno.env.get('RAZORPAY_KEY_SECRET')

    if (razorpayKeySecret && razorpayKeySecret !== 'YOUR_RAZORPAY_KEY_SECRET' && !razorpayAccountId) {
      try {
        const basicAuth = btoa(`${razorpayKeyId}:${razorpayKeySecret}`)
        const rzpAccRes = await fetch('https://api.razorpay.com/v1/accounts', {
          method: 'POST',
          headers: {
            'Authorization': `Basic ${basicAuth}`,
            'Content-Type': 'application/json'
          },
          body: JSON.stringify({
            email: user.email,
            phone: user.phone || '9999999999',
            legal_business_name: accountHolderName,
            business_type: 'individual',
            contact_name: accountHolderName,
            profile: {
              category: 'real_estate',
              subcategory: 'accommodation'
            }
          })
        })

        if (rzpAccRes.ok) {
          const accData = await rzpAccRes.json()
          razorpayAccountId = accData.id
        } else {
          console.warn("Razorpay account onboarding returned non-200:", await rzpAccRes.text())
        }
      } catch (err) {
        console.warn("Razorpay linked account creation skipped/deferred:", err)
      }
    }

    // Determine onboarding verification status based strictly on authoritative provider evidence
    const isProviderVerified = Boolean(razorpayAccountId && !razorpayAccountId.startsWith('acc_mock'));
    const onboardingStatus = isProviderVerified ? 'Verified' : 'Verification Pending';
    const payoutEligibility = isProviderVerified;
    const verifiedAt = isProviderVerified ? new Date().toISOString() : null;

    // Upsert into owner_payment_accounts
    const { data: savedAccount, error: saveError } = await supabaseService
      .from('owner_payment_accounts')
      .upsert({
        owner_id: user.id,
        account_holder_name: accountHolderName.trim(),
        bank_name: bankName.trim(),
        account_number_masked: maskedNumber,
        account_number_hash: accountHash,
        ifsc_code: ifscCode.trim().toUpperCase(),
        upi_vpa: upiVpa ? upiVpa.trim() : null,
        razorpay_account_id: isProviderVerified ? razorpayAccountId : null,
        onboarding_status: onboardingStatus,
        payout_eligibility: payoutEligibility,
        verified_at: verifiedAt,
        updated_at: new Date().toISOString()
      }, { onConflict: 'owner_id' })
      .select()
      .single()

    if (saveError) {
      return new Response(JSON.stringify({ error: saveError.message }), {
        status: 500,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    return new Response(JSON.stringify({
      success: true,
      account: {
        id: savedAccount.id,
        accountHolderName: savedAccount.account_holder_name,
        bankName: savedAccount.bank_name,
        accountNumberMasked: savedAccount.account_number_masked,
        ifscCode: savedAccount.ifsc_code,
        onboardingStatus: savedAccount.onboarding_status,
        payoutEligibility: savedAccount.payout_eligibility
      }
    }), {
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })

  } catch (err: any) {
    return new Response(JSON.stringify({ error: err.message }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })
  }
})
