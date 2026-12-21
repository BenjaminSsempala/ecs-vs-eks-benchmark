// Run once inside the VPC to create and seed separate benchmark databases.
const { Client } = require('pg');
async function connect(database) {
  const client = new Client({ database });
  await client.connect();
  return client;
}
async function main() {
  const admin = await connect('shopnow');
  try {
    for (const name of ['shopnow_ecs', 'shopnow_eks']) {
      const exists = await admin.query('SELECT 1 FROM pg_database WHERE datname = $1', [name]);
      if (!exists.rowCount) await admin.query(`CREATE DATABASE "${name}"`);
      const db = await connect(name);
      try {
        await db.query(`CREATE TABLE IF NOT EXISTS products (id integer PRIMARY KEY, name text NOT NULL, price numeric(10,2) NOT NULL CHECK (price >= 0))`);
        await db.query(`INSERT INTO products (id, name, price) VALUES (1, 'Coffee mug', 12.50), (2, 'Notebook', 8.00), (3, 'Tote bag', 15.00) ON CONFLICT (id) DO NOTHING`);
      } finally { await db.end(); }
    }
  } finally { await admin.end(); }
}
main().catch(error => { console.error('Seed failed:', error.message); process.exitCode = 1; });
