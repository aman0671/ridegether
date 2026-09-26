export function createDeleteAccountInvoker({ functions, functionName }) {
  return async function invokeDeleteAccount() {
    const { data, error } = await functions.invoke(functionName, {
      body: { action: 'delete_account', endLedRides: false },
    });

    if (error) {
      const context = error?.context;
      if (context && typeof context.json === 'function') {
        try {
          const payload = await context.json();
          if (payload && typeof payload.error === 'string') {
            return { error: payload.error };
          }
        } catch {
          // Fall through to the neutral server_error result below.
        }
      }
      return { error: 'server_error' };
    }

    if (data && typeof data.error === 'string') {
      return { error: data.error };
    }
    if (data && (data.deletion === 'complete' || data.deletion === 'pending')) {
      return { deletion: data.deletion };
    }
    return { error: 'server_error' };
  };
}
