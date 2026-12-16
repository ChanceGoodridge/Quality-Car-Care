import { useEffect, useState } from 'react';
import { LogOut } from 'lucide-react';
import { Alert, Logo, Spinner } from '@/components/ui';
import { supabase } from '@/lib/supabase';
import { signIn, signOut, signUpStaff } from '@/lib/api';
import { AdvisorCalendar } from '@/pages/staff/AdvisorCalendar';

export function StaffApp() {
  const [session, setSession] = useState<{ email: string } | null>(null);
  const [checking, setChecking] = useState(true);

  useEffect(() => {
    (async () => {
      const { data } = await supabase.auth.getSession();
      if (data.session?.user.email) setSession({ email: data.session.user.email });
      setChecking(false);
    })();
  }, []);

  if (checking) {
    return <div className="flex min-h-screen items-center justify-center text-neutral-400"><Spinner className="h-8 w-8" /></div>;
  }
  if (!session) return <StaffSignIn onSignedIn={(email) => setSession({ email })} />;
  return <StaffHome email={session.email} onSignOut={() => { signOut(); setSession(null); }} />;
}

async function activeSelfProfile(): Promise<{ active: boolean; found: boolean }> {
  const { data: userData } = await supabase.auth.getUser();
  const uid = userData.user?.id;
  if (!uid) return { active: false, found: false };
  const { data } = await supabase
    .from('staff_profiles')
    .select('active')
    .eq('id', uid)
    .maybeSingle();
  return { active: !!data?.active, found: !!data };
}

function StaffSignIn({ onSignedIn }: { onSignedIn: (email: string) => void }) {
  const [mode, setMode] = useState<'signin' | 'signup'>('signin');
  const [fullName, setFullName] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const submit = async () => {
    setBusy(true); setError(null);
    if (mode === 'signup') {
      const res = await signUpStaff(email.trim(), password, fullName.trim());
      setBusy(false);
      if (res.error) { setError(res.error); return; }
    } else {
      const res = await signIn(email.trim(), password);
      setBusy(false);
      if (res.error) { setError(res.error); return; }
    }

    const profile = await activeSelfProfile();
    if (!profile.found || !profile.active) {
      await signOut();
      setError('Your account was created but needs approval from an active staff member before you can sign in.');
      return;
    }
    onSignedIn(email.trim());
  };

  return (
    <div className="flex min-h-screen flex-col items-center justify-center bg-neutral-100 px-4">
      <div className="card w-full max-w-sm space-y-4 p-6">
        <Logo />
        <h1 className="text-lg font-bold text-neutral-900">
          {mode === 'signin' ? 'Staff sign in' : 'Create staff account'}
        </h1>
        {mode === 'signup' && (
          <div>
            <label className="field-label" htmlFor="sname">Your name</label>
            <input id="sname" className="field-input" type="text" autoComplete="name" value={fullName} onChange={(e) => setFullName(e.target.value)} />
          </div>
        )}
        <div>
          <label className="field-label" htmlFor="semail">Work email</label>
          <input id="semail" className="field-input" type="email" autoComplete="email" value={email} onChange={(e) => setEmail(e.target.value)} />
        </div>
        <div>
          <label className="field-label" htmlFor="spass">Password</label>
          <input id="spass" className="field-input" type="password" autoComplete={mode === 'signin' ? 'current-password' : 'new-password'} value={password} onChange={(e) => setPassword(e.target.value)} />
          {mode === 'signup' && <p className="mt-1 text-xs text-neutral-500">At least 6 characters.</p>}
        </div>
        {error && <Alert kind="error">{error}</Alert>}
        <button
          className="btn-primary w-full"
          disabled={busy || !email || password.length < 6 || (mode === 'signup' && fullName.trim().length < 2)}
          onClick={submit}
        >
          {busy ? <Spinner /> : mode === 'signin' ? 'Sign in' : 'Create account'}
        </button>
        <button
          className="text-center text-xs font-medium text-neutral-500 hover:text-neutral-700"
          onClick={() => { setMode(mode === 'signin' ? 'signup' : 'signin'); setError(null); }}
        >
          {mode === 'signin' ? 'First time? Create the admin account' : 'Already have an account? Sign in'}
        </button>
        <a href="#/" className="block text-center text-xs font-medium text-neutral-500 hover:text-neutral-700">Back to customer booking</a>
      </div>
    </div>
  );
}

function StaffHome({ email, onSignOut }: { email: string; onSignOut: () => void }) {
  return (
    <div className="min-h-screen bg-neutral-100">
      <header className="bg-neutral-900">
        <div className="mx-auto flex max-w-4xl items-center justify-between px-4 py-4">
          <Logo light />
          <div className="flex items-center gap-3">
            <span className="hidden text-xs font-medium text-neutral-400 sm:block">{email}</span>
            <button onClick={onSignOut} className="rounded-lg p-2 text-neutral-300 transition hover:bg-neutral-800 hover:text-white" aria-label="Sign out">
              <LogOut className="h-4 w-4" />
            </button>
          </div>
        </div>
      </header>

      <main className="mx-auto max-w-4xl space-y-4 px-4 pb-24 pt-6">
        <div>
          <h1 className="text-lg font-bold text-neutral-900">Advisor calendar</h1>
          <p className="text-sm text-neutral-500">Tap any appointment to review details or update its status.</p>
        </div>
        <AdvisorCalendar />
      </main>
    </div>
  );
}
