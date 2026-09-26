import assert from 'node:assert/strict';
import test from 'node:test';
import * as deletionModule from '../delete-account/deletion_controller.mjs';

const { createDeletionController, isLinkedAccountUser } = deletionModule;

const REDIRECT_URL = 'https://ridegether.netlify.app/delete-account';

function makeAuth({
  session = null,
  signInWithOAuthError,
  signInWithOAuthResultError,
  signInWithOtpError,
  signInWithOtpResultError,
  signOutError,
  signOutResultError,
  getSessionResultError,
} = {}) {
  const calls = { signInWithOAuth: [], signInWithOtp: [], signOut: [] };
  return {
    calls,
    async getSession() {
      return { data: { session }, error: getSessionResultError };
    },
    async signInWithOAuth(args) {
      calls.signInWithOAuth.push(args);
      if (signInWithOAuthError) throw signInWithOAuthError;
      return { data: null, error: signInWithOAuthResultError };
    },
    async signInWithOtp(args) {
      calls.signInWithOtp.push(args);
      if (signInWithOtpError) throw signInWithOtpError;
      return { data: null, error: signInWithOtpResultError };
    },
    async signOut(args) {
      calls.signOut.push(args);
      if (signOutError) throw signOutError;
      return { error: signOutResultError };
    },
  };
}

function collectStates() {
  const states = [];
  return { states, onStateChange: (state) => states.push(state) };
}

test('isLinkedAccountUser identifies google/email identities on a non-anonymous user', () => {
  assert.equal(isLinkedAccountUser(null), false);
  assert.equal(
    isLinkedAccountUser({ is_anonymous: true, identities: [{ provider: 'google' }] }),
    false,
  );
  assert.equal(isLinkedAccountUser({ is_anonymous: false, identities: [] }), false);
  assert.equal(
    isLinkedAccountUser({ is_anonymous: false, identities: [{ provider: 'phone' }] }),
    false,
  );
  assert.equal(
    isLinkedAccountUser({ is_anonymous: false, identities: [{ provider: 'google' }] }),
    true,
  );
  assert.equal(
    isLinkedAccountUser({ is_anonymous: false, identities: [{ provider: 'email' }] }),
    true,
  );
});

test('no session becomes signedOut', async () => {
  const auth = makeAuth({ session: null });
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.initialize();

  assert.equal(states.at(-1).phase, 'signedOut');
});

test('a returned getSession error becomes a neutral auth error', async () => {
  const auth = makeAuth({
    session: null,
    getSessionResultError: new Error('session storage failed'),
  });
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.initialize();

  assert.deepEqual(states.at(-1), {
    phase: 'error',
    errorCode: 'auth_failed',
    authenticated: false,
  });
});

test('an anonymous guest becomes guest and cannot call deletion', async () => {
  const auth = makeAuth({ session: { user: { is_anonymous: true, identities: [] } } });
  let deleteCalls = 0;
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => {
      deleteCalls++;
      return { deletion: 'complete' };
    },
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.initialize();
  assert.equal(states.at(-1).phase, 'guest');

  await controller.confirmDeletion();
  assert.equal(deleteCalls, 0);
  assert.equal(states.at(-1).phase, 'guest');
});

test('a non-anonymous user without a Google or email identity becomes ineligible and cannot call deletion', async () => {
  const auth = makeAuth({
    session: { user: { is_anonymous: false, identities: [{ provider: 'phone' }] } },
  });
  let deleteCalls = 0;
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => {
      deleteCalls++;
      return { deletion: 'complete' };
    },
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.initialize();
  assert.equal(states.at(-1).phase, 'ineligible');

  await controller.confirmDeletion();
  assert.equal(deleteCalls, 0);
  assert.equal(states.at(-1).phase, 'ineligible');
});

test('Google sign-in uses signInWithOAuth with the redirect URL', async () => {
  const auth = makeAuth({ session: null });
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange: () => {},
  });

  await controller.signInWithGoogle();

  assert.deepEqual(auth.calls.signInWithOAuth, [
    { provider: 'google', options: { redirectTo: REDIRECT_URL } },
  ]);
});

test('a returned Google auth error becomes a neutral auth error', async () => {
  const auth = makeAuth({ signInWithOAuthResultError: new Error('provider disabled') });
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.signInWithGoogle();

  assert.deepEqual(states.at(-1), {
    phase: 'error',
    errorCode: 'auth_failed',
    authenticated: false,
  });
});

test('email sign-in trims input and disables account creation', async () => {
  const auth = makeAuth({ session: null });
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange: () => {},
  });

  await controller.sendMagicLink('  rider@example.com  ');

  assert.deepEqual(auth.calls.signInWithOtp, [
    {
      email: 'rider@example.com',
      options: { emailRedirectTo: REDIRECT_URL, shouldCreateUser: false },
    },
  ]);
});

test('invalid email is rejected locally without an auth call', async () => {
  const auth = makeAuth({ session: null });
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.sendMagicLink('not-an-email');

  assert.equal(auth.calls.signInWithOtp.length, 0);
  assert.equal(states.at(-1).phase, 'error');
  assert.equal(states.at(-1).errorCode, 'invalid_email');
});

test('an unknown-address response uses the same neutral emailSent copy as an existing address', async () => {
  const auth = makeAuth({ session: null });
  const statesA = [];
  const statesB = [];
  const knownController = createDeletionController({
    auth,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange: (state) => statesA.push(state),
  });
  const unknownController = createDeletionController({
    auth,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange: (state) => statesB.push(state),
  });

  await knownController.sendMagicLink('existing@example.com');
  await unknownController.sendMagicLink('unknown@example.com');

  assert.deepEqual(statesA.at(-1), statesB.at(-1));
  assert.equal(statesA.at(-1).phase, 'emailSent');
});

test('complete signs out with local scope and becomes complete', async () => {
  const auth = makeAuth({
    session: { user: { is_anonymous: false, identities: [{ provider: 'google' }] } },
  });
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.initialize();
  await controller.confirmDeletion();

  assert.deepEqual(auth.calls.signOut, [{ scope: 'local' }]);
  assert.equal(states.at(-1).phase, 'complete');
  assert.equal(states.at(-1).warningCode, undefined);
});

test('a local sign-out failure after complete remains complete with a warning code', async () => {
  const auth = makeAuth({
    session: { user: { is_anonymous: false, identities: [{ provider: 'google' }] } },
    signOutResultError: new Error('local storage unavailable'),
  });
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.initialize();
  await controller.confirmDeletion();

  const final = states.at(-1);
  assert.equal(final.phase, 'complete');
  assert.equal(final.warningCode, 'local_sign_out_failed');
  assert.equal(JSON.stringify(final).includes('local storage unavailable'), false);
  assert.equal(JSON.stringify(final).toLowerCase().includes('cleared'), false);
});

test('an authenticated deletion error remains retryable', async () => {
  const auth = makeAuth({
    session: { user: { is_anonymous: false, identities: [{ provider: 'google' }] } },
  });
  let calls = 0;
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => {
      calls++;
      return calls === 1 ? { error: 'server_error' } : { deletion: 'complete' };
    },
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.initialize();
  await controller.confirmDeletion();
  assert.deepEqual(states.at(-1), {
    phase: 'error',
    errorCode: 'server_error',
    authenticated: true,
  });

  await controller.retryDeletion();
  assert.equal(calls, 2);
  assert.equal(states.at(-1).phase, 'complete');
});

test('a returned manual sign-out error does not claim the browser is signed out', async () => {
  const auth = makeAuth({ signOutResultError: new Error('storage unavailable') });
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.signOut();

  assert.deepEqual(states.at(-1), {
    phase: 'error',
    errorCode: 'local_sign_out_failed',
    authenticated: true,
  });
});

test('view state hides destructive controls outside the ready phase', () => {
  assert.equal(typeof deletionModule.getDeletionView, 'function');

  assert.deepEqual(deletionModule.getDeletionView({ phase: 'signedOut' }), {
    showAuthentication: true,
    showAccount: false,
    showStartDelete: false,
    showRetry: false,
    showSignOut: false,
  });
  assert.deepEqual(deletionModule.getDeletionView({ phase: 'ready' }), {
    showAuthentication: false,
    showAccount: true,
    showStartDelete: true,
    showRetry: false,
    showSignOut: true,
  });
  assert.deepEqual(deletionModule.getDeletionView({ phase: 'pending' }), {
    showAuthentication: false,
    showAccount: true,
    showStartDelete: false,
    showRetry: true,
    showSignOut: true,
  });
  assert.deepEqual(deletionModule.getDeletionView({
    phase: 'error',
    authenticated: true,
  }), {
    showAuthentication: false,
    showAccount: true,
    showStartDelete: false,
    showRetry: true,
    showSignOut: true,
  });
  assert.deepEqual(deletionModule.getDeletionView({ phase: 'leaderBlocked' }), {
    showAuthentication: false,
    showAccount: true,
    showStartDelete: false,
    showRetry: false,
    showSignOut: true,
  });
  assert.deepEqual(deletionModule.getDeletionView({ phase: 'complete' }), {
    showAuthentication: false,
    showAccount: true,
    showStartDelete: false,
    showRetry: false,
    showSignOut: false,
  });
});

test('pending remains authenticated and retryDeletion invokes the same false-only adapter again', async () => {
  const auth = makeAuth({
    session: { user: { is_anonymous: false, identities: [{ provider: 'email' }] } },
  });
  let calls = 0;
  const responses = [{ deletion: 'pending' }, { deletion: 'complete' }];
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => {
      const response = responses[calls];
      calls++;
      return response;
    },
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.initialize();
  await controller.confirmDeletion();
  assert.equal(states.at(-1).phase, 'pending');
  assert.equal(calls, 1);

  await controller.retryDeletion();
  assert.equal(calls, 2);
  assert.equal(states.at(-1).phase, 'complete');
});

test('leader_must_end_before_account_delete becomes leaderBlocked and never retries with a different request', async () => {
  const auth = makeAuth({
    session: { user: { is_anonymous: false, identities: [{ provider: 'google' }] } },
  });
  let calls = 0;
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => {
      calls++;
      return { error: 'leader_must_end_before_account_delete' };
    },
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });

  await controller.initialize();
  await controller.confirmDeletion();

  assert.equal(states.at(-1).phase, 'leaderBlocked');
  assert.equal(calls, 1);

  await controller.retryDeletion();
  assert.equal(calls, 1);
  assert.equal(states.at(-1).phase, 'leaderBlocked');
});

test('auth and deletion failures expose neutral copy and do not claim success', async () => {
  const authFailure = makeAuth({
    session: null,
    signInWithOAuthError: new Error('network down'),
  });
  const { states: googleStates, onStateChange: onGoogleChange } = collectStates();
  const googleController = createDeletionController({
    auth: authFailure,
    invokeDeleteAccount: async () => ({ deletion: 'complete' }),
    redirectUrl: REDIRECT_URL,
    onStateChange: onGoogleChange,
  });
  await googleController.signInWithGoogle();
  assert.equal(googleStates.at(-1).phase, 'error');
  assert.equal(googleStates.at(-1).errorCode, 'auth_failed');
  assert.equal(JSON.stringify(googleStates.at(-1)).includes('network down'), false);

  const auth = makeAuth({
    session: { user: { is_anonymous: false, identities: [{ provider: 'google' }] } },
  });
  const { states, onStateChange } = collectStates();
  const controller = createDeletionController({
    auth,
    invokeDeleteAccount: async () => {
      throw new Error('server exploded');
    },
    redirectUrl: REDIRECT_URL,
    onStateChange,
  });
  await controller.initialize();
  await controller.confirmDeletion();
  assert.equal(states.at(-1).phase, 'error');
  assert.equal(states.at(-1).errorCode, 'server_error');
  assert.equal(JSON.stringify(states.at(-1)).includes('server exploded'), false);
});
