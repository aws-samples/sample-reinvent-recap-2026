-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- 2. Attach the Redshift Serverless workgroup as handle rs. IAM only: no database password anywhere.
ATTACH '' AS rs (TYPE redshift, WORKGROUP '${WORKGROUP}', ACCOUNT_ID '${ACCOUNT_ID}', REGION '${REGION}', DATABASE '${DATABASE}', ${CREDENTIAL});
-- Redshift maps your IAM identity to a database user
SELECT * FROM redshift_query('rs', 'SELECT current_user, current_database()');
