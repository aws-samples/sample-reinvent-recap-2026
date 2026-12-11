-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- A deliberately bad migration: it drops a column and rewrites every row.
ALTER TABLE orders DROP COLUMN legacy_code
;;
UPDATE orders SET status = 'cancelled', amount = 0
