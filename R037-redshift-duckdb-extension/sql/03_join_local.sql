-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- 3. Redshift does the aggregation, so only 4 rows come back to DuckDB
SELECT * FROM redshift_query('rs', $$SELECT region_code, COUNT(*) AS orders, SUM(amount) AS revenue FROM r037_sales GROUP BY region_code ORDER BY region_code$$);
-- 4. One statement: the warehouse result joined with a CSV that only exists on this laptop
SELECT w.region_code, r.region_name, r.manager, w.orders, w.revenue, r.target_usd, round(100 * w.revenue / r.target_usd, 1) AS pct_of_target
FROM redshift_query('rs', $$SELECT region_code, COUNT(*) AS orders, SUM(amount) AS revenue FROM r037_sales GROUP BY region_code$$) AS w
JOIN read_csv('${DATA_DIR}/local_regions.csv') AS r USING (region_code)
ORDER BY pct_of_target DESC;
-- 5. Write the same join straight to a local Parquet file
COPY (
  SELECT w.region_code, r.region_name, r.manager, w.orders, w.revenue, r.target_usd, round(100 * w.revenue / r.target_usd, 1) AS pct_of_target
  FROM redshift_query('rs', $$SELECT region_code, COUNT(*) AS orders, SUM(amount) AS revenue FROM r037_sales GROUP BY region_code$$) AS w
  JOIN read_csv('${DATA_DIR}/local_regions.csv') AS r USING (region_code)
) TO '${OUT_DIR}/out.parquet' (FORMAT parquet);
SELECT count(*) AS rows_in_parquet, sum(orders) AS orders, sum(revenue) AS revenue FROM read_parquet('${OUT_DIR}/out.parquet');
-- 6. Keep a local copy as a DuckDB table (stored in out/demo.duckdb), then query it with no Redshift call
CREATE OR REPLACE TABLE regional_revenue AS
  SELECT w.region_code, r.region_name, w.orders, w.revenue, r.target_usd
  FROM redshift_query('rs', $$SELECT region_code, COUNT(*) AS orders, SUM(amount) AS revenue FROM r037_sales GROUP BY region_code$$) AS w
  JOIN read_csv('${DATA_DIR}/local_regions.csv') AS r USING (region_code);
SELECT region_name, revenue, target_usd FROM regional_revenue ORDER BY revenue DESC;
