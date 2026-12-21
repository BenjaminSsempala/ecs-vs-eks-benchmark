const http = require('node:http');

function createServer({ db, cache }) {
  return http.createServer(async (req, res) => {
    const respond = (status, body) => {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(body));
    };
    if (req.method !== 'GET' || !['/live', '/health', '/api/products'].includes(req.url)) {
      return respond(404, { error: 'Not found' });
    }
    // Liveness: the process is up; deliberately checks no dependencies
    if (req.url === '/live') return respond(200, { status: 'alive' });
    try {
      if (req.url === '/health') {
        await db.query('SELECT 1');
        await cache.ping();
        return respond(200, { status: 'ok' });
      }
      const { rows } = await db.query('SELECT id, name, price::text AS price FROM products ORDER BY id');
      const views = await cache.incr(process.env.REDIS_COUNTER_KEY || 'shopnow:catalogue:views');
      return respond(200, { products: rows, views });
    } catch (err) {
      console.error('Dependency unavailable:', err.message);
      return respond(503, { error: 'Catalogue temporarily unavailable' });
    }
  });
}

async function main() {
  const { Pool } = require('pg');
  const { createClient } = require('redis');
  const db = new Pool({ connectionString: process.env.DATABASE_URL });
  const cache = createClient({ url: process.env.REDIS_URL });
  cache.on('error', err => console.error('Redis:', err.message));
  await cache.connect();
  const server = createServer({ db, cache });
  server.listen(process.env.PORT || 3000, '0.0.0.0');
  async function shutdown() {
    server.close(async () => { await cache.close(); await db.end(); process.exit(0); });
  }
  process.on('SIGTERM', shutdown);
  process.on('SIGINT', shutdown);
}
if (require.main === module) main().catch(err => { console.error(err); process.exit(1); });
module.exports = { createServer };
