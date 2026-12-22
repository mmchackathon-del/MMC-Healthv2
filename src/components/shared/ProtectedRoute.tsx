import React, { useEffect } from 'react';
import { Lock } from 'lucide-react';
import { useApp } from '../../context/AppContext';
import { useAuth } from '../../context/AuthContext';
import type { AppRole } from '../../types/database';
import { canAccessRoleArea, getDashboardRouteForRoles } from '../../utils/authValidation';
import { AppLink } from '../ui/Button';
import { LoadingState } from '../ui/Feedback';
import { SupabaseNotice } from './SupabaseNotice';

export function ProtectedRoute({
  requiredRole,
  children,
}: {
  requiredRole?: AppRole;
  children: React.ReactNode;
}) {
  const { p2, t, navigate } = useApp();
  const { configured, loading, user, roles, sessionExpired } = useAuth();

  const isUnauthorizedRole =
    !loading && configured && Boolean(user) && Boolean(requiredRole) && !canAccessRoleArea(roles, requiredRole!);
  const fallbackRoute = getDashboardRouteForRoles(roles);

  useEffect(() => {
    if (isUnauthorizedRole) {
      navigate(fallbackRoute, { replace: true });
    }
  }, [isUnauthorizedRole, fallbackRoute, navigate]);

  if (loading) {
    return (
      <div className="mx-auto max-w-3xl px-4 py-12 sm:px-6 lg:px-8">
        <LoadingState label={t.common.loading} />
      </div>
    );
  }

  if (!configured || !user) {
    return (
      <div className="mx-auto max-w-2xl px-4 py-12 sm:px-6 lg:px-8 lg:py-20">
        <div className="rounded-xl border border-border bg-surface p-6 sm:p-8">
          <div className="flex h-11 w-11 items-center justify-center rounded-lg bg-brand-soft text-brand">
            <Lock className="h-5 w-5" aria-hidden="true" />
          </div>
          <h1 className="mt-4 font-display text-2xl font-bold tracking-tight text-ink">
            {p2.auth.accessRequiredTitle}
          </h1>
          <p className="mt-2 text-base leading-relaxed text-ink-muted">
            {sessionExpired ? p2.auth.sessionExpiredBanner : p2.auth.accessRequiredBody}
          </p>

          <div className="mt-5">
            <SupabaseNotice />
          </div>

          <div className="mt-6 flex flex-wrap gap-3">
            <AppLink to="/signin" variant="primary" size="md">
              {t.nav.signIn}
            </AppLink>
            <AppLink to="/register" variant="outline" size="md">
              {t.nav.register}
            </AppLink>
            <AppLink to="/settings" variant="ghost" size="md">
              {p2.accountMenu.settings}
            </AppLink>
          </div>
        </div>
      </div>
    );
  }

  if (isUnauthorizedRole) {
    return (
      <div className="mx-auto max-w-3xl px-4 py-12 sm:px-6 lg:px-8">
        <LoadingState label={p2.auth.redirectingToDashboard} />
      </div>
    );
  }

  return <>{children}</>;
}
