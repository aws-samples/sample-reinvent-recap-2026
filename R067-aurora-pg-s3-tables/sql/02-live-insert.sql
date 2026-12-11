-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- Tutorial step 10: the row you insert live. It has no ssn.
INSERT INTO public.demo_customers (id, name) VALUES (1001, 'cdc_probe') ON CONFLICT (id) DO NOTHING
