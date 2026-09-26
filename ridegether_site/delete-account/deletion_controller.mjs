const LINKED_PROVIDERS = new Set(['google', 'email']);

function isValidEmail(value) {
  return typeof value === 'string' && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value.trim());
}

export function isLinkedAccountUser(user) {
  if (!user || user.is_anonymous) return false;
  const identities = Array.isArray(user.identities) ? user.identities : [];
  return identities.some((identity) => LINKED_PROVIDERS.has(identity?.provider));
}

export function getDeletionView(state) {
  const phase = state?.phase;
  const authenticatedError = phase === 'error' && state?.authenticated === true;
  const showAccount = authenticatedError || [
    'ready',
    'deleting',
    'pending',
    'leaderBlocked',
    'complete',
  ].includes(phase);
  return {
    showAuthentication:
      !showAccount && phase !== 'loading' && phase !== 'complete',
    showAccount,
    showStartDelete: phase === 'ready',
    showRetry: phase === 'pending' || authenticatedError,
    showSignOut:
      authenticatedError || ['ready', 'pending', 'leaderBlocked'].includes(phase),
  };
}

export function createDeletionController({
  auth,
  invokeDeleteAccount,
  redirectUrl,
  onStateChange,
}) {
  let state = { phase: 'loading' };

  function emit(next) {
    state = next;
    onStateChange?.(state);
  }

  async function initialize() {
    emit({ phase: 'loading' });
    let sessionResult;
    try {
      sessionResult = await auth.getSession();
    } catch {
      emit({ phase: 'error', errorCode: 'auth_failed', authenticated: false });
      return;
    }
    if (sessionResult?.error) {
      emit({ phase: 'error', errorCode: 'auth_failed', authenticated: false });
      return;
    }
    const { data } = sessionResult;
    const user = data?.session?.user ?? null;
    if (!user) {
      emit({ phase: 'signedOut' });
      return;
    }
    if (user.is_anonymous) {
      emit({ phase: 'guest' });
      return;
    }
    if (!isLinkedAccountUser(user)) {
      emit({ phase: 'ineligible' });
      return;
    }
    emit({ phase: 'ready' });
  }

  async function signInWithGoogle() {
    try {
      const { error } = await auth.signInWithOAuth({
        provider: 'google',
        options: { redirectTo: redirectUrl },
      });
      if (error) {
        emit({ phase: 'error', errorCode: 'auth_failed', authenticated: false });
      }
    } catch {
      emit({ phase: 'error', errorCode: 'auth_failed', authenticated: false });
    }
  }

  async function sendMagicLink(email) {
    const trimmed = typeof email === 'string' ? email.trim() : '';
    if (!isValidEmail(trimmed)) {
      emit({ phase: 'error', errorCode: 'invalid_email' });
      return;
    }
    try {
      const { error } = await auth.signInWithOtp({
        email: trimmed,
        options: { emailRedirectTo: redirectUrl, shouldCreateUser: false },
      });
      if (error) {
        emit({ phase: 'emailSent' });
        return;
      }
      emit({ phase: 'emailSent' });
    } catch {
      emit({ phase: 'error', errorCode: 'auth_failed', authenticated: false });
    }
  }

  async function runDeletion() {
    emit({ phase: 'deleting' });
    let result;
    try {
      result = await invokeDeleteAccount();
    } catch {
      emit({ phase: 'error', errorCode: 'server_error', authenticated: true });
      return;
    }
    if (result?.error === 'leader_must_end_before_account_delete') {
      emit({ phase: 'leaderBlocked' });
      return;
    }
    if (result?.error) {
      emit({ phase: 'error', errorCode: result.error, authenticated: true });
      return;
    }
    if (result?.deletion === 'pending') {
      emit({ phase: 'pending' });
      return;
    }
    if (result?.deletion === 'complete' || result?.deletion === 'already_deleted') {
      let warningCode;
      try {
        const { error } = await auth.signOut({ scope: 'local' });
        if (error) warningCode = 'local_sign_out_failed';
      } catch {
        warningCode = 'local_sign_out_failed';
      }
      emit(warningCode ? { phase: 'complete', warningCode } : { phase: 'complete' });
      return;
    }
    emit({ phase: 'error', errorCode: 'server_error', authenticated: true });
  }

  async function confirmDeletion() {
    if (state.phase !== 'ready') return;
    await runDeletion();
  }

  async function retryDeletion() {
    const retryableError = state.phase === 'error' && state.authenticated === true;
    if (state.phase !== 'pending' && !retryableError) return;
    await runDeletion();
  }

  async function signOut() {
    try {
      const { error } = await auth.signOut({ scope: 'local' });
      if (error) {
        emit({
          phase: 'error',
          errorCode: 'local_sign_out_failed',
          authenticated: true,
        });
        return;
      }
    } catch {
      emit({
        phase: 'error',
        errorCode: 'local_sign_out_failed',
        authenticated: true,
      });
      return;
    }
    emit({ phase: 'signedOut' });
  }

  return {
    initialize,
    signInWithGoogle,
    sendMagicLink,
    confirmDeletion,
    retryDeletion,
    signOut,
    getState: () => state,
  };
}
