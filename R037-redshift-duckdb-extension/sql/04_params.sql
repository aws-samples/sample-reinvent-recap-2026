-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- 7. Pass values with params := [...] instead of pasting them into the SQL text ($1, $2 are bound by the driver)
SELECT * FROM redshift_query('rs',
  $$SELECT region_code, COUNT(*) AS orders, SUM(amount) AS revenue FROM r037_sales WHERE sold_on >= $1::date AND region_code = $2 GROUP BY region_code$$,
  params := ['2026-11-01', 'EU']);
