-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- The Athena queries of the demo (tutorial steps 9 to 11). Replace r067-tables with your table bucket name
-- and <integration_id> with the integration's ID (hyphens become underscores). run.sh does both for you.

-- Step 9: the initial full sync. Expect 3.
SELECT count(*) FROM "s3tablescatalog/r067-tables"."demo_testdb"."public_demo_customers";

-- Step 9: no ssn column in the result.
SELECT * FROM "s3tablescatalog/r067-tables"."demo_testdb"."public_demo_customers" ORDER BY id LIMIT 10;

-- Step 10: after the live insert of id 1001 (a few minutes).
SELECT * FROM "s3tablescatalog/r067-tables"."demo_testdb"."public_demo_customers" WHERE id = 1001;

-- Step 11: per-table status. Expect target_table_current_state = SYNCED.
SELECT source_table_name, target_table_name, target_table_current_state, status_reason
FROM "s3tablescatalog/r067-tables"."integrations_metadata"."integration_table_status_<integration_id>";
