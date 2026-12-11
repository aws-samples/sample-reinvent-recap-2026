-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- --emulator mode: the Emulator has no endpoint the extension can connect to, so the warehouse result
-- comes from the Data API as JSON (out/warehouse_revenue.json) and takes the place of redshift_query.
SELECT * FROM read_json('${OUT_DIR}/warehouse_revenue.json') ORDER BY region_code;
-- The same one-statement join with the local CSV
SELECT w.region_code, r.region_name, r.manager, w.orders, w.revenue, r.target_usd, round(100 * w.revenue / r.target_usd, 1) AS pct_of_target
FROM read_json('${OUT_DIR}/warehouse_revenue.json') AS w
JOIN read_csv('${DATA_DIR}/local_regions.csv') AS r USING (region_code)
ORDER BY pct_of_target DESC;
COPY (
  SELECT w.region_code, r.region_name, r.manager, w.orders, w.revenue, r.target_usd, round(100 * w.revenue / r.target_usd, 1) AS pct_of_target
  FROM read_json('${OUT_DIR}/warehouse_revenue.json') AS w
  JOIN read_csv('${DATA_DIR}/local_regions.csv') AS r USING (region_code)
) TO '${OUT_DIR}/out.parquet' (FORMAT parquet);
SELECT count(*) AS rows_in_parquet, sum(orders) AS orders, round(sum(revenue), 2) AS revenue FROM read_parquet('${OUT_DIR}/out.parquet');
