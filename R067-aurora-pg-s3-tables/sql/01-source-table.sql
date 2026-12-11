-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- Tutorial step 6: a source table WITH a primary key (the integration replicates only tables that have one).
-- ssn is sample sensitive data; the integration's data rules leave it out of the Iceberg table.
-- Statements are separated by a line holding only ";;" (the RDS Data API runs one statement per call).
CREATE TABLE IF NOT EXISTS public.demo_customers (
  id INT PRIMARY KEY,
  name VARCHAR(100),
  ssn VARCHAR(11),
  created_at TIMESTAMP DEFAULT now()
)
;;
INSERT INTO public.demo_customers (id, name, ssn) VALUES
  (1, 'first row', '000-00-0001'), (2, 'second row', '000-00-0002'), (3, 'third row', '000-00-0003')
ON CONFLICT (id) DO NOTHING
