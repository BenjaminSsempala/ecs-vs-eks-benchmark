const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const page = fs.readFileSync(path.join(__dirname, 'index.html'));
const backend = new URL(process.env.BACKEND_URL || 'http://backend:3000');
const server = http.createServer((req, res) => {
  if (req.url === '/health') { res.writeHead(200); return res.end('ok'); }
  if (req.url === '/api/products') {
    const upstream = http.request(new URL(req.url, backend), { method: req.method, timeout: 5000 }, response => {
      res.writeHead(response.statusCode, { 'content-type': response.headers['content-type'] || 'application/json' });
      response.pipe(res);
    });
    upstream.on('timeout', () => upstream.destroy());
    upstream.on('error', () => { if (!res.headersSent) res.writeHead(502, { 'content-type': 'application/json' }); res.end(JSON.stringify({ error: 'Backend unavailable' })); });
    return upstream.end();
  }
  if (req.url !== '/' || req.method !== 'GET') { res.writeHead(404); return res.end(); }
  res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
  res.end(page);
}).listen(process.env.PORT || 8080, '0.0.0.0');

// As PID 1 in a container, Node ignores SIGTERM unless it is handled: finish requests, then exit
const shutdown = () => server.close(() => process.exit(0));
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
