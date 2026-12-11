-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- One statement per line group, separated by a line containing only ";;" (lambda/payload.py splits on it; the runner runs each in turn).
CREATE TABLE IF NOT EXISTS orders (
  id          bigserial PRIMARY KEY,
  customer_id int            NOT NULL,
  status      text           NOT NULL,
  amount      numeric(10,2)  NOT NULL,
  legacy_code text           NOT NULL,
  created_at  timestamptz    NOT NULL DEFAULT now()
)
;;
INSERT INTO orders (customer_id, status, amount, legacy_code, created_at)
SELECT (random()*5000)::int, (ARRAY['new','paid','shipped','returned'])[1+(random()*3)::int],
       round((random()*500)::numeric,2), 'L' || g, now() - (random()*365 || ' days')::interval
FROM generate_series(1, 200000) g
