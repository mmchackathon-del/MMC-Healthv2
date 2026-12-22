import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import type { Session, User } from '@supabase/supabase-js';
import { getSupabaseConfigStatus, isSupabaseConfigured, supabase, type SupabaseConfigStatus } from '../lib/supabase';
import {
  loadAccountBundle,
  signOutFromSupabase,
} from '../lib/authService';
import type { AccountBundle, AppRole } from '../types/database';
import { getPrimaryRole } from '../utils/authValidation';

interface AuthContextValue {
  configStatus: SupabaseConfigStatus;
  configured: boolean;
  loading: boolean;
  session: Session | null;
  user: User | null;
  account: AccountBundle | null;
  roles: AppRole[];
  primaryRole: AppRole;
  sessionExpired: boolean;
  clearSessionExpired: () => void;
  refreshAccount: () => Promise<void>;
  signOut: () => Promise<void>;
}

const AuthContext = createContext<AuthContextValue | null>(null);

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const configStatus = useMemo(() => getSupabaseConfigStatus(), []);
  const [loading, setLoading] = useState<boolean>(isSupabaseConfigured);
  const [session, setSession] = useState<Session | null>(null);
  const [account, setAccount] = useState<AccountBundle | null>(null);
  const [sessionExpired, setSessionExpired] = useState(false);

  const bundleRequestRef = useRef(0);
  const activeUserIdRef = useRef<string | null>(null);

  const loadBundleForUser = useCallback(async (userId: string) => {
    const requestId = ++bundleRequestRef.current;
    const res = await loadAccountBundle(userId);
    if (requestId !== bundleRequestRef.current) return;
    if (res.ok && res.data) {
      setAccount(res.data);
    } else {
      setAccount(null);
    }
  }, []);

  useEffect(() => {
    if (!isSupabaseConfigured || !supabase) {
      setLoading(false);
      return;
    }

    let mounted = true;
    let hadActiveSession = false;

    supabase.auth.getSession().then(({ data }) => {
      if (!mounted) return;
      const initialSession = data.session ?? null;
      hadActiveSession = Boolean(initialSession);
      activeUserIdRef.current = initialSession?.user?.id ?? null;
      setSession(initialSession);
      if (initialSession?.user) {
        void loadBundleForUser(initialSession.user.id).finally(() => {
          if (mounted) setLoading(false);
        });
      } else {
        setAccount(null);
        setLoading(false);
      }
    });

    const { data: listener } = supabase.auth.onAuthStateChange((event, nextSession) => {
      if (!mounted) return;
      if (event === 'SIGNED_OUT' && hadActiveSession) {
        setSessionExpired(true);
      }
      const nextUserId = nextSession?.user?.id ?? null;
      const previousUserId = activeUserIdRef.current;
      const userChanged = nextUserId !== previousUserId;

      hadActiveSession = Boolean(nextSession);
      activeUserIdRef.current = nextUserId;
      setSession(nextSession);

      if (nextUserId) {
        setSessionExpired(false);
        if (userChanged) {
          setAccount(null);
          setLoading(true);
          void loadBundleForUser(nextUserId).finally(() => {
            if (mounted && activeUserIdRef.current === nextUserId) {
              setLoading(false);
            }
          });
        } else if (event !== 'TOKEN_REFRESHED') {
          void loadBundleForUser(nextUserId);
        }
      } else {
        bundleRequestRef.current += 1;
        setAccount(null);
        setLoading(false);
      }
    });

    return () => {
      mounted = false;
      listener.subscription.unsubscribe();
    };
  }, [loadBundleForUser]);

  const refreshAccount = useCallback(async () => {
    if (session?.user) {
      await loadBundleForUser(session.user.id);
    }
  }, [session, loadBundleForUser]);

  const signOut = useCallback(async () => {
    bundleRequestRef.current += 1;
    activeUserIdRef.current = null;
    await signOutFromSupabase();
    setSessionExpired(false);
    setSession(null);
    setAccount(null);
    setLoading(false);
  }, []);

  const clearSessionExpired = useCallback(() => setSessionExpired(false), []);

  const roles = useMemo<AppRole[]>(() => account?.roles ?? [], [account]);
  const primaryRole = useMemo<AppRole>(() => getPrimaryRole(roles), [roles]);

  const value = useMemo<AuthContextValue>(
    () => ({
      configStatus,
      configured: isSupabaseConfigured,
      loading,
      session,
      user: session?.user ?? null,
      account,
      roles,
      primaryRole,
      sessionExpired,
      clearSessionExpired,
      refreshAccount,
      signOut,
    }),
    [
      configStatus,
      loading,
      session,
      account,
      roles,
      primaryRole,
      sessionExpired,
      clearSessionExpired,
      refreshAccount,
      signOut,
    ]
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth() {
  const ctx = useContext(AuthContext);
  if (!ctx) {
    throw new Error('useAuth must be used inside AuthProvider');
  }
  return ctx;
}
