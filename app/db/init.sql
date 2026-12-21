CREATE TABLE IF NOT EXISTS products (
  id integer PRIMARY KEY,
  name text NOT NULL,
  price numeric(10,2) NOT NULL CHECK (price >= 0)
);
INSERT INTO products (id, name, price) VALUES
  (1, 'Coffee mug', 12.50),
  (2, 'Notebook', 8.00),
  (3, 'Tote bag', 15.00)
ON CONFLICT (id) DO NOTHING;
