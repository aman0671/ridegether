import assert from 'node:assert/strict';
import test from 'node:test';
import { createDeleteAccountInvoker } from '../delete-account/delete_api.mjs';

function makeFunctions({ data, error } = {}) {
  const calls = [];
  return {
    calls,
    async invoke(name, options) {
      calls.push({ name, options });
      return { data: data ?? null, error: error ?? null };
    },
  };
}

test('invoker always sends the literal false endLedRides action body', async () => {
  const functions = makeFunctions({ data: { deletion: 'complete' } });
  const invoke = createDeleteAccountInvoker({ functions, functionName: 'ride-api-v2' });

  await invoke();

  assert.equal(functions.calls.length, 1);
  assert.deepEqual(functions.calls[0], {
    name: 'ride-api-v2',
    options: { body: { action: 'delete_account', endLedRides: false } },
  });
});

test('normalizes a complete deletion response, discarding extra fields', async () => {
  const functions = makeFunctions({ data: { deletion: 'complete', extra: 'discarded' } });
  const invoke = createDeleteAccountInvoker({ functions, functionName: 'ride-api-v2' });

  const result = await invoke();

  assert.deepEqual(result, { deletion: 'complete' });
});

test('normalizes a pending deletion response', async () => {
  const functions = makeFunctions({ data: { deletion: 'pending' } });
  const invoke = createDeleteAccountInvoker({ functions, functionName: 'ride-api-v2' });

  const result = await invoke();

  assert.deepEqual(result, { deletion: 'pending' });
});

test('normalizes a leader error from successful response data', async () => {
  const functions = makeFunctions({
    data: { error: 'leader_must_end_before_account_delete' },
  });
  const invoke = createDeleteAccountInvoker({ functions, functionName: 'ride-api-v2' });

  const result = await invoke();

  assert.deepEqual(result, { error: 'leader_must_end_before_account_delete' });
});

test('normalizes a leader error from a non-2xx error context payload', async () => {
  const functions = makeFunctions({
    error: {
      context: {
        json: async () => ({ error: 'leader_must_end_before_account_delete' }),
      },
    },
  });
  const invoke = createDeleteAccountInvoker({ functions, functionName: 'ride-api-v2' });

  const result = await invoke();

  assert.deepEqual(result, { error: 'leader_must_end_before_account_delete' });
});

test('falls back to server_error when the error context cannot be parsed', async () => {
  const functions = makeFunctions({
    error: {
      context: {
        json: async () => {
          throw new Error('invalid json');
        },
      },
    },
  });
  const invoke = createDeleteAccountInvoker({ functions, functionName: 'ride-api-v2' });

  const result = await invoke();

  assert.deepEqual(result, { error: 'server_error' });
});

test('falls back to server_error when there is no usable error context', async () => {
  const functions = makeFunctions({ error: {} });
  const invoke = createDeleteAccountInvoker({ functions, functionName: 'ride-api-v2' });

  const result = await invoke();

  assert.deepEqual(result, { error: 'server_error' });
});

test('invoking once never calls the Edge Function a second time', async () => {
  const functions = makeFunctions({ data: { deletion: 'complete' } });
  const invoke = createDeleteAccountInvoker({ functions, functionName: 'ride-api-v2' });

  await invoke();

  assert.equal(functions.calls.length, 1);
});
