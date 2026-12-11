import React, { useState } from 'react';
import { supabase } from '../App';

export default function LoginView({ onLoginSuccess }) {
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [name, setName] = useState('');
  const [twoFACode, setTwoFACode] = useState('');
  const [totpFactorId, setTotpFactorId] = useState(null);
  const [error, setError] = useState('');
  const [successMessage, setSuccessMessage] = useState('');
  const [step, setStep] = useState(1); // 1: Email/Password, 2: 2FA Verification
  const [loading, setLoading] = useState(false);
  const [isSignUp, setIsSignUp] = useState(false);

  const handleNextStep = async (e) => {
    e.preventDefault();
    if (!email || !password) {
      setError('Please fill in both Email and Password fields.');
      return;
    }
    if (isSignUp && !name) {
      setError('Please enter your Full Name.');
      return;
    }
    
    setLoading(true);
    setError('');
    setSuccessMessage('');

    if (isSignUp) {
      const allowedDomain = import.meta.env?.VITE_ADMIN_INVITE_DOMAIN;
      if (allowedDomain && !email.toLowerCase().endsWith(allowedDomain.toLowerCase())) {
        setError(`Admin registration requires an authorized email domain (${allowedDomain}).`);
        setLoading(false);
        return;
      }

      try {
        const { data, error: signUpError } = await supabase.auth.signUp({
          email: email,
          password: password,
          options: {
            data: {
              name: name,
              role: 'admin'
            },
            emailRedirectTo: 'https://campusstay-admindashboard.vercel.app'
          }
        });

        if (signUpError) {
          setError(signUpError.message);
        } else {
          setSuccessMessage('Admin account registered successfully! A confirmation link was sent to your email. Click it to verify your account.');
          setIsSignUp(false);
        }
      } catch (err) {
        setError(err.message || 'Registration failed.');
      } finally {
        setLoading(false);
      }
    } else {
      try {
        // Authenticate with Supabase
        const { data, error: authError } = await supabase.auth.signInWithPassword({
          email: email,
          password: password,
        });

        if (authError) {
          setError(authError.message || 'Invalid email or password.');
          setLoading(false);
          return;
        }

        // Verify account profile and permissions
        const { data: profile } = await supabase
          .from('users')
          .select('role, blocked')
          .eq('id', data.user.id)
          .single();

        if (profile?.blocked) {
          setError('Forbidden: This administrative account has been suspended or blocked.');
          await supabase.auth.signOut();
          setLoading(false);
          return;
        }

        // Check authoritative admin_user_roles table
        const { data: adminRoleData } = await supabase
          .from('admin_user_roles')
          .select('role, is_active')
          .eq('user_id', data.user.id)
          .eq('is_active', true)
          .maybeSingle();

        if (!adminRoleData && profile?.role !== 'admin') {
          setError('Forbidden: Account does not possess an active administrator role.');
          await supabase.auth.signOut();
          setLoading(false);
          return;
        }

        // Check if MFA TOTP is enrolled for this user
        try {
          const { data: factors } = await supabase.auth.mfa.listFactors();
          const verifiedTotp = factors?.totp?.find(f => f.status === 'verified');
          if (verifiedTotp) {
            setTotpFactorId(verifiedTotp.id);
            setStep(2);
            setLoading(false);
            return;
          }
        } catch (mfaErr) {
          console.warn("MFA factor inspection notice:", mfaErr);
        }

        // If no MFA enrolled, authenticated admin session is ready
        onLoginSuccess();
      } catch (err) {
        setError(err.message || 'Authentication error.');
      } finally {
        setLoading(false);
      }
    }
  };

  const handleLogin = async (e) => {
    e.preventDefault();
    if (!twoFACode || twoFACode.length !== 6) {
      setError('Enter a valid 6-digit 2FA authentication token.');
      return;
    }
    setLoading(true);
    setError('');

    try {
      if (totpFactorId) {
        const { data: challengeData, error: challengeError } = await supabase.auth.mfa.challenge({
          factorId: totpFactorId,
        });
        if (challengeError) throw challengeError;

        const { error: verifyError } = await supabase.auth.mfa.verify({
          factorId: totpFactorId,
          challengeId: challengeData.id,
          code: twoFACode,
        });
        if (verifyError) throw verifyError;
      }
      onLoginSuccess();
    } catch (err) {
      setError(err.message || 'Failed to verify 2FA token. Please check code and try again.');
    } finally {
      setLoading(false);
    }
  };

  return (
    <div style={{
      display: 'flex',
      alignItems: 'center',
      justifyContent: 'center',
      minHeight: '100vh',
      position: 'relative',
      overflow: 'hidden'
    }}>
      <div className="bg-glow-1"></div>
      <div className="bg-glow-2"></div>

      <div className="glass fade-in" style={{
        width: '420px',
        padding: '40px',
        border: '1px solid rgba(0, 0, 0, 0.06)',
        display: 'flex',
        flexDirection: 'column',
        gap: '24px'
      }}>
        <div style={{ textAlign: 'center' }}>
          <h1 style={{
            background: 'linear-gradient(135deg, var(--primary) 0%, var(--secondary) 100%)',
            WebkitBackgroundClip: 'text',
            WebkitTextFillColor: 'transparent',
            fontSize: '32px',
            fontWeight: '700',
            marginBottom: '8px'
          }}>CampusStay</h1>
          <p style={{ color: 'var(--text-muted)', fontSize: '14px' }}>
            Supabase Administrative Access Portal
          </p>
        </div>

        {error && (
          <div style={{
            background: 'rgba(239, 68, 68, 0.15)',
            border: '1px solid var(--danger)',
            color: 'var(--text-primary)',
            padding: '12px',
            borderRadius: 'var(--radius-md)',
            fontSize: '13px',
            textAlign: 'center'
          }}>
            ⚠️ {error}
          </div>
        )}

        {successMessage && (
          <div style={{
            background: 'rgba(16, 185, 129, 0.15)',
            border: '1px solid var(--accent)',
            color: 'var(--text-primary)',
            padding: '12px',
            borderRadius: 'var(--radius-md)',
            fontSize: '13px',
            textAlign: 'center'
          }}>
            ✅ {successMessage}
          </div>
        )}

        {step === 1 ? (
          <form onSubmit={handleNextStep} style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
            {isSignUp && (
              <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
                <label htmlFor="name-input" style={{ fontSize: '13px', color: 'var(--text-muted)', fontWeight: '600' }}>Full Name</label>
                <input
                  id="name-input"
                  type="text"
                  placeholder="John Doe"
                  value={name}
                  onChange={(e) => setName(e.target.value)}
                  required
                />
              </div>
            )}

            <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
              <label htmlFor="email-input" style={{ fontSize: '13px', color: 'var(--text-muted)', fontWeight: '600' }}>Admin Email Address</label>
              <input
                id="email-input"
                type="email"
                placeholder={isSignUp ? "admin@organization.com" : "admin@campusstay.com"}
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                required
              />
            </div>
            
            <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
              <label htmlFor="password-input" style={{ fontSize: '13px', color: 'var(--text-muted)', fontWeight: '600' }}>Credential Password</label>
              <input
                id="password-input"
                type="password"
                placeholder="••••••••••••"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                required
              />
            </div>

            <button type="submit" id="next-btn" style={{ marginTop: '8px' }} disabled={loading}>
              {loading ? 'Processing...' : isSignUp ? 'Register Admin Account →' : 'Verify Password →'}
            </button>

            <div style={{ textAlign: 'center', marginTop: '4px' }}>
              <span style={{ fontSize: '13px', color: 'var(--text-muted)' }}>
                {isSignUp ? 'Already registered?' : 'Need a live admin account?'}
                <button
                  type="button"
                  onClick={() => {
                    setIsSignUp(!isSignUp);
                    setError('');
                    setSuccessMessage('');
                  }}
                  style={{
                    background: 'none',
                    border: 'none',
                    boxShadow: 'none',
                    padding: '0',
                    color: 'var(--primary)',
                    cursor: 'pointer',
                    fontSize: '13px',
                    fontWeight: 'bold',
                    marginLeft: '6px',
                    textDecoration: 'underline'
                  }}
                >
                  {isSignUp ? 'Sign In' : 'Sign Up'}
                </button>
              </span>
            </div>
          </form>
        ) : (
          <form onSubmit={handleLogin} style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
            <div style={{ textAlign: 'center' }}>
              <p style={{ fontSize: '14px', color: 'var(--text-primary)', marginBottom: '8px' }}>
                Password accepted. Enter your 6-digit Authenticator verification token.
              </p>
              <span style={{ fontSize: '12px', color: 'var(--text-muted)' }}>
                Checking credential: <strong>{email}</strong>
              </span>
            </div>

            <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
              <label htmlFor="2fa-input" style={{ fontSize: '13px', color: 'var(--text-muted)', fontWeight: '600', textAlign: 'center' }}>Authenticator MFA Code</label>
              <input
                id="2fa-input"
                type="text"
                maxLength="6"
                placeholder="123456"
                value={twoFACode}
                onChange={(e) => setTwoFACode(e.target.value.replace(/\D/g, ''))}
                style={{ textAlign: 'center', fontSize: '22px', letterSpacing: '8px' }}
                required
              />
            </div>

            <div style={{ display: 'flex', gap: '12px', marginTop: '8px' }}>
              <button type="button" className="secondary" onClick={() => setStep(1)} style={{ flex: 1 }}>
                ← Back
              </button>
              <button type="submit" id="login-btn" style={{ flex: 2 }}>
                Confirm Access
              </button>
            </div>
          </form>
        )}

        <div style={{ borderTop: '1px solid var(--border-glass)', paddingTop: '16px', textAlign: 'center' }}>
          <span style={{ fontSize: '11px', color: 'var(--text-dark)' }}>
            SECURED BY POSTGRESQL RLS & SUPABASE JWT
          </span>
        </div>
      </div>
    </div>
  );
}
