import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';
import {
  createDeletionController,
  getDeletionView,
} from './deletion_controller.mjs';
import { createDeleteAccountInvoker } from './delete_api.mjs';

const CONFIG = window.RIDEGETHER_CONFIG || {};
const REDIRECT_URL = `${location.origin}/delete-account`;
const STORAGE_KEY = 'ridegether-delete-account-auth';

const els = {
  status: document.querySelector('#deletion-status'),
  signedOutSection: document.querySelector('#signed-out-section'),
  signedInSection: document.querySelector('#signed-in-section'),
  googleButton: document.querySelector('#google-sign-in'),
  emailForm: document.querySelector('#email-form'),
  emailInput: document.querySelector('#email'),
  startDeleteButton: document.querySelector('#start-delete'),
  confirmationGroup: document.querySelector('#delete-confirmation'),
  confirmDeleteButton: document.querySelector('#confirm-delete'),
  retryDeleteButton: document.querySelector('#retry-delete'),
  signOutButton: document.querySelector('#sign-out'),
};

const STATUS_COPY = {
  loading: 'Loading your account…',
  guest: 'Sign in with the Google or email account linked to your RideGether profile to delete it.',
  ineligible: 'This session has no linked Google or email account to delete.',
  emailSent: 'If that address matches a RideGether account, a sign-in link has been sent.',
  deleting: 'Deleting your account…',
  pending:
    'Deletion is still processing. Your account has not been confirmed deleted. Retry to check the cleanup status.',
  leaderBlocked: 'End the ride in the RideGether app before deleting your account, then return here.',
  complete: 'Your account has been deleted.',
  error: 'Something went wrong. Please check your connection and try again.',
};

const LOCAL_SIGN_OUT_WARNING =
  'Your account has been deleted, but this browser session could not be cleared. Close this page and clear its site data before using this browser again.';

function show(element, visible) {
  element?.classList.toggle('hidden', !visible);
}

function setStatus(message) {
  if (els.status) els.status.textContent = message || '';
}

function render(state) {
  const view = getDeletionView(state);
  const status = state.warningCode === 'local_sign_out_failed'
    ? LOCAL_SIGN_OUT_WARNING
    : STATUS_COPY[state.phase] ?? '';
  setStatus(status);
  show(els.signedOutSection, view.showAuthentication);
  show(els.signedInSection, view.showAccount);
  show(els.startDeleteButton, view.showStartDelete);
  show(els.confirmationGroup, false);
  show(els.retryDeleteButton, view.showRetry);
  show(els.signOutButton, view.showSignOut);
  if (els.startDeleteButton) els.startDeleteButton.disabled = state.phase === 'deleting';
  if (els.confirmDeleteButton) els.confirmDeleteButton.disabled = state.phase === 'deleting';
}

if (CONFIG.supabaseUrl && CONFIG.supabaseKey) {
  const supabase = createClient(CONFIG.supabaseUrl, CONFIG.supabaseKey, {
    auth: {
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: true,
      storageKey: STORAGE_KEY,
    },
  });

  const invokeDeleteAccount = createDeleteAccountInvoker({
    functions: supabase.functions,
    functionName: CONFIG.apiFunction || 'ride-api-v2',
  });

  const controller = createDeletionController({
    auth: supabase.auth,
    invokeDeleteAccount,
    redirectUrl: REDIRECT_URL,
    onStateChange: render,
  });

  els.googleButton?.addEventListener('click', () => controller.signInWithGoogle());

  els.emailForm?.addEventListener('submit', (event) => {
    event.preventDefault();
    controller.sendMagicLink(els.emailInput?.value ?? '');
  });

  els.startDeleteButton?.addEventListener('click', () => show(els.confirmationGroup, true));
  els.confirmDeleteButton?.addEventListener('click', () => controller.confirmDeletion());
  els.retryDeleteButton?.addEventListener('click', () => controller.retryDeletion());
  els.signOutButton?.addEventListener('click', () => controller.signOut());

  controller.initialize();
} else {
  setStatus('RideGether account deletion is not configured for this deployment.');
}
