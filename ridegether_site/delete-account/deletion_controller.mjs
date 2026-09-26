const LINKED_PROVIDERS = new Set(['google', 'email']);

function isValidEmail(value) {
  return typeof value === 'string' && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value.trim());
}

export function isLinkedAccountUser(user) {
  if (!user || user.is_anonymous) return false;
  const identities = Array.isArray(user.identities) ? user.identities : [];
  return identities.some((identity) => LINKED_PROVIDERS.has(identity?.provider));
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
    const { data } = await auth.getSession();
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
      await auth.signInWithOAuth({
        provider: 'google',
        options: { redirectTo: redirectUrl },
      });
    } catch {
      emit({ phase: 'error', errorCode: 'auth_failed' });
    }
  }

  async function sendMagicLink(email) {
    const trimmed = typeof email === 'string' ? email.trim() : '';
    if (!isValidEmail(trimmed)) {
      emit({ phase: 'error', errorCode: 'invalid_email' });
      return;
    }
    try {
      await auth.signInWithOtp({
        email: trimmed,
        options: { emailRedirectTo: redirectUrl, shouldCreateUser: false },
      });
      emit({ phase: 'emailSent' });
    } catch {
      emit({ phase: 'error', errorCode: 'auth_failed' });
    }
  }

  async function runDeletion() {
    emit({ phase: 'deleting' });
    let result;
    try {
      result = await invokeDeleteAccount();
    } catch {
      emit({ phase: 'error', errorCode: 'server_error' });
      return;
    }
    if (result?.error === 'leader_must_end_before_account_delete') {
      emit({ phase: 'leaderBlocked' });
      return;
    }
    if (result?.error) {
      emit({ phase: 'error', errorCode: result.error });
      return;
    }
    if (result?.deletion === 'pending') {
      emit({ phase: 'pending' });
      return;
    }
    if (result?.deletion === 'complete' || result?.deletion === 'already_deleted') {
      let warningCode;
      try {
        await auth.signOut({ scope: 'local' });
      } catch {
        warningCode = 'local_sign_out_failed';
      }
      emit(warningCode ? { phase: 'complete', warningCode } : { phase: 'complete' });
      return;
    }
    emit({ phase: 'error', errorCode: 'server_error' });
  }

  async function confirmDeletion() {
    if (state.phase !== 'ready') return;
    await runDeletion();
  }

  async function retryDeletion() {
    if (state.phase !== 'pending') return;
    await runDeletion();
  }

  async function signOut() {
    try {
      await auth.signOut({ scope: 'local' });
    } catch {
      // Best-effort local sign-out; the caller still transitions to signedOut.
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
