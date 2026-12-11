-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- --local mode has no Redshift. A plain DuckDB table named warehouse_revenue stands in for the redshift_query result.
CREATE TABLE warehouse_revenue AS SELECT region_code, COUNT(*) AS orders, SUM(amount) AS revenue FROM r037_sales GROUP BY region_code;
-- Stand-in for redshift_query: the aggregation result (4 rows)
SELECT * FROM warehouse_revenue ORDER BY region_code;
-- The same one-statement join, with the local table where redshift_query would be
SELECT w.region_code, r.region_name, r.manager, w.orders, w.revenue, r.target_usd, round(100 * w.revenue / r.target_usd, 1) AS pct_of_target
FROM warehouse_revenue AS w
JOIN read_csv('${DATA_DIR}/local_regions.csv') AS r USING (region_code)
ORDER BY pct_of_target DESC;
COPY (
  SELECT w.region_code, r.region_name, r.manager, w.orders, w.revenue, r.target_usd, round(100 * w.revenue / r.target_usd, 1) AS pct_of_target
  FROM warehouse_revenue AS w
  JOIN read_csv('${DATA_DIR}/local_regions.csv') AS r USING (region_code)
) TO '${OUT_DIR}/out.parquet' (FORMAT parquet);
SELECT count(*) AS rows_in_parquet, sum(orders) AS orders, sum(revenue) AS revenue FROM read_parquet('${OUT_DIR}/out.parquet');
