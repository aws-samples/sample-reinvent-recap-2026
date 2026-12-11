-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- 1. Register the AWS extension repository (one time per machine; OR REPLACE makes re-runs safe), install and load
CREATE OR REPLACE EXTENSION REPOSITORY aws.amazon.com;
INSTALL redshift FROM aws.amazon.com;
LOAD redshift FROM aws.amazon.com;
-- Which release is loaded
SELECT extension_name, extension_version, installed, loaded FROM duckdb_extensions() WHERE extension_name = 'redshift';
