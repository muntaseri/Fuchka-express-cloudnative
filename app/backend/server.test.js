'use strict';

const assert = require('node:assert/strict');
const { once } = require('node:events');
const test = require('node:test');
const { createApp } = require('./server');

async function withServer(pool, run) {
  const server = createApp(pool).listen(0, '127.0.0.1');
  await once(server, 'listening');
  try {
    await run(`http://127.0.0.1:${server.address().port}`);
  } finally {
    server.close();
  }
}

test('health endpoint reports healthy database', async () => {
  await withServer({ query: async () => ({ rows: [{ '?column?': 1 }] }) }, async (baseUrl) => {
    const response = await fetch(`${baseUrl}/health`);
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { status: 'ok', database: 'ok' });
  });
});

test('health endpoint returns 503 when database is unavailable', async () => {
  const loggedErrors = [];
  const originalError = console.error;
  console.error = (...args) => loggedErrors.push(args);

  try {
    await withServer({ query: async () => { throw new Error('database offline'); } }, async (baseUrl) => {
      const response = await fetch(`${baseUrl}/health`);
      assert.equal(response.status, 503);
      assert.deepEqual(await response.json(), { status: 'error', database: 'unavailable' });
    });
  } finally {
    console.error = originalError;
  }

  assert.match(loggedErrors[0][0], /^ERROR /);
});
