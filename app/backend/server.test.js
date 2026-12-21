const { test } = require('node:test');
const assert = require('node:assert/strict');
const { createServer } = require('./server');

async function request(deps, path) {
  const server = createServer(deps);
  return new Promise(resolve => {
    const response = {
      writeHead(status) { this.status = status; },
      end(body) { resolve({ status: this.status, json: JSON.parse(body) }); }
    };
    server.emit('request', { method: 'GET', url: path }, response);
  });
}

test('catalogue returns products and the incremented counter', async () => {
  const db = { query: async () => ({ rows: [{ id: 1, name: 'Coffee', price: '12.50' }] }) };
  const cache = { incr: async () => 3 };
  const response = await request({ db, cache }, '/api/products');
  assert.equal(response.status, 200);
  assert.deepEqual(response.json, { products: [{ id: 1, name: 'Coffee', price: '12.50' }], views: 3 });
});

test('catalogue reports unavailable dependencies', async () => {
  const db = { query: async () => { throw new Error('unavailable'); } };
  const response = await request({ db, cache: {} }, '/api/products');
  assert.equal(response.status, 503);
  assert.deepEqual(response.json, { error: 'Catalogue temporarily unavailable' });
});

test('liveness endpoint does not touch dependencies', async () => {
  const fail = async () => { throw new Error('should not be called'); };
  const response = await request({ db: { query: fail }, cache: { ping: fail } }, '/live');
  assert.equal(response.status, 200);
});

test('health endpoint checks both dependencies', async () => {
  const db = { query: async () => ({ rows: [] }) };
  const cache = { ping: async () => 'PONG' };
  assert.equal((await request({ db, cache }, '/health')).status, 200);
});
