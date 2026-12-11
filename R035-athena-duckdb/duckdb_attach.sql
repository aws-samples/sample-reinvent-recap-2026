-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- Local DuckDB (v2.x) attached to the Athena DuckDB workgroup, then a join with a local CSV.
-- The Athena extension needs DuckDB v2.x (duckdb 2.0.1 is on PyPI). This file is not yet verified against
-- AWS. Statements follow
-- https://docs.aws.amazon.com/athena/latest/ug/connect-with-duckdb-extension.html
-- Run:  duckdb -init duckdb_attach.sql        (after ./run.sh --real-aws; workgroup r035-duckdb)
-- The Region ('us-east-1'), workgroup ('r035-duckdb') and database (r035_demo) below are the config.yaml
-- defaults. If you changed region or name_prefix there, change them here too, or the ATTACH targets
-- another Region or workgroup.

CREATE EXTENSION REPOSITORY aws.amazon.com;
INSTALL athena FROM aws.amazon.com;
LOAD athena FROM aws.amazon.com;
CREATE SECRET athena_creds (TYPE aws, PROVIDER credential_chain, REGION 'us-east-1', REFRESH 'auto');
ATTACH 'arn:aws:athena' AS ath (TYPE athena, Region 'us-east-1', WorkGroup 'r035-duckdb', Secret 'athena_creds');

-- A small local file: which sales region each country belongs to.
CREATE TABLE regions AS SELECT * FROM (VALUES
  ('US','Americas'),('CA','Americas'),('BR','Americas'),('MX','Americas'),
  ('GB','EMEA'),('DE','EMEA'),('FR','EMEA'),('ES','EMEA'),('IT','EMEA'),('NL','EMEA'),('SE','EMEA'),('ZA','EMEA'),
  ('JP','APAC'),('IN','APAC'),('AU','APAC'),('KR','APAC')) t(country, sales_region);
-- Same thing from a CSV file instead:  CREATE TABLE regions AS SELECT * FROM 'regions.csv';

-- Aggregation runs on Athena; the join runs locally on the small result.
SELECT r.sales_region, SUM(a.orders) AS orders, SUM(a.revenue) AS revenue
FROM (SELECT country, COUNT(*) AS orders, SUM(amount) AS revenue FROM ath.r035_demo.events GROUP BY country) a
JOIN regions r USING (country)
GROUP BY r.sales_region ORDER BY revenue DESC;
