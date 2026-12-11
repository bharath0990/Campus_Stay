// Supabase Edge Function: match-roommates (TypeScript Deno standard)
// Phase 3 Privacy Hardening: Strips PII (email/phone), uses user_public_profiles, multidimensional compatibility scoring
import { serve } from "https://deno.land/std@0.168.0/http/server.ts"
import { createClient } from "https://esm.sh/@supabase/supabase-js@2"

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

serve(async (req) => {
  // Handle CORS Preflight
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  try {
    // 1. Initialise Supabase Client from inside the cluster environment
    const authHeader = req.headers.get('Authorization') ?? ''
    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? ''
    const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? ''

    const supabaseClient = createClient(
      supabaseUrl,
      supabaseAnonKey,
      { global: { headers: { Authorization: authHeader } } }
    )

    // Authenticate client
    const { data: { user }, error: authError } = await supabaseClient.auth.getUser()
    if (authError || !user) {
      return new Response(JSON.stringify({ error: 'Unauthorized Access' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }
      })
    }

    // 2. Fetch target user profile and preferences via privacy-safe public view or own record
    const { data: targetUser } = await supabaseClient
      .from('user_public_profiles')
      .select('id, name, preferences')
      .eq('id', user.id)
      .maybeSingle()

    const tPref = targetUser?.preferences || {}

    // 3. Query other students via privacy barrier view (EXCLUDES email, phone, documents)
    const { data: students, error: queryError } = await supabaseClient
      .from('user_public_profiles')
      .select('id, name, profile_pic, trust_score, preferences, role')
      .eq('role', 'student')
      .neq('id', user.id)
      .limit(50)

    if (queryError) {
      throw queryError
    }

    // 4. Multidimensional compatibility scoring
    const matches = (students || []).map((oStudent: any) => {
      const oPref = oStudent.preferences || {}
      let totalScore = 0
      const breakdown = []

      // 4.1 College / Campus Match (20 pts)
      const targetCollege = (tPref.college || tPref.university || '').toString().trim().toLowerCase()
      const otherCollege = (oPref.college || oPref.university || '').toString().trim().toLowerCase()
      let collegeScore = 10
      if (targetCollege && otherCollege && (targetCollege === otherCollege || targetCollege.includes(otherCollege) || otherCollege.includes(targetCollege))) {
        collegeScore = 20
      }
      totalScore += collegeScore
      breakdown.push({ criteria: 'Campus Proximity', score: collegeScore, max: 20 })

      // 4.2 Budget Match (25 pts)
      const targetMin = Number(tPref.budgetMin) || 3000
      const targetMax = Number(tPref.budgetMax) || 15000
      const targetAvgBudget = (targetMin + targetMax) / 2

      const otherMin = Number(oPref.budgetMin) || 3000
      const otherMax = Number(oPref.budgetMax) || 15000
      const otherAvgBudget = (otherMin + otherMax) / 2

      const budgetDiff = Math.abs(targetAvgBudget - otherAvgBudget)
      const budgetScore = Math.max(5, Math.min(25, Math.round(25 - (budgetDiff / 400))))
      totalScore += budgetScore
      breakdown.push({ criteria: 'Budget Overlap', score: budgetScore, max: 25 })

      // 4.3 Sleep Habit Match (20 pts)
      let sleepScore = 6
      const tSleep = (tPref.sleepHabit || 'flexible').toString().toLowerCase()
      const oSleep = (oPref.sleepHabit || 'flexible').toString().toLowerCase()
      if (tSleep === oSleep) {
        sleepScore = 20
      } else if (tSleep === 'flexible' || oSleep === 'flexible') {
        sleepScore = 14
      }
      totalScore += sleepScore
      breakdown.push({ criteria: 'Sleep Schedule', score: sleepScore, max: 20 })

      // 4.4 Cleanliness Match (20 pts)
      let cleanScore = 8
      const tClean = (tPref.cleanliness || 'moderate').toString().toLowerCase()
      const oClean = (oPref.cleanliness || 'moderate').toString().toLowerCase()
      if (tClean === oClean) {
        cleanScore = 20
      } else if (
        (tClean === 'moderate' || oClean === 'moderate') ||
        (tClean === 'medium' || oClean === 'medium')
      ) {
        cleanScore = 14
      }
      totalScore += cleanScore
      breakdown.push({ criteria: 'Cleanliness Standards', score: cleanScore, max: 20 })

      // 4.5 Social / Lifestyle / Dietary Match (15 pts)
      let socialScore = 8
      const tDiet = (tPref.dietary || tPref.diet || 'any').toString().toLowerCase()
      const oDiet = (oPref.dietary || oPref.diet || 'any').toString().toLowerCase()
      if (tDiet === oDiet || tDiet === 'any' || oDiet === 'any') {
        socialScore += 4
      }
      const tSocial = (tPref.socialStatus || 'balanced').toString().toLowerCase()
      const oSocial = (oPref.socialStatus || 'balanced').toString().toLowerCase()
      if (tSocial === oSocial) {
        socialScore += 3
      }
      socialScore = Math.min(15, socialScore)
      totalScore += socialScore
      breakdown.push({ criteria: 'Lifestyle & Habits', score: socialScore, max: 15 })

      // STRICT PRIVACY: Do NOT return email or phone
      return {
        uid: oStudent.id,
        name: oStudent.name,
        profilePic: oStudent.profile_pic,
        trustScore: oStudent.trust_score || 85,
        college: oPref.college || oPref.university || 'Campus Student',
        sleepHabit: oPref.sleepHabit || 'Flexible',
        cleanliness: oPref.cleanliness || 'Moderate',
        matchPercentage: Math.min(100, Math.round(totalScore)),
        breakdown
      }
    }).sort((a: any, b: any) => b.matchPercentage - a.matchPercentage)

    return new Response(JSON.stringify({ matches }), {
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })

  } catch (err: any) {
    return new Response(JSON.stringify({ error: err.message }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })
  }
})
