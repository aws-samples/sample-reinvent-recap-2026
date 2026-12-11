-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- The warehouse table. Runs on Redshift through the Data API (and on DuckDB in --local mode).
-- Safe to re-run: it empties the table before it fills it. Teardown deletes the whole workgroup.
CREATE TABLE IF NOT EXISTS r037_sales (sale_id INTEGER, region_code VARCHAR(8), product VARCHAR(32), amount DECIMAL(10,2), sold_on DATE);
DELETE FROM r037_sales;
INSERT INTO r037_sales VALUES
  (1,'NA','Laptop',1200.00,'2026-10-03'),(2,'NA','Dock',180.50,'2026-10-11'),(3,'NA','Monitor',410.00,'2026-10-19'),
  (4,'NA','Laptop',1150.00,'2026-11-02'),(5,'NA','Headset',89.99,'2026-11-09'),(6,'NA','Monitor',395.25,'2026-11-21'),
  (7,'EU','Laptop',1180.00,'2026-10-05'),(8,'EU','Dock',175.00,'2026-10-14'),(9,'EU','Monitor',405.50,'2026-10-27'),
  (10,'EU','Laptop',1210.00,'2026-11-04'),(11,'EU','Headset',92.40,'2026-11-12'),(12,'EU','Dock',169.99,'2026-11-25'),
  (13,'APAC','Laptop',1090.00,'2026-10-07'),(14,'APAC','Monitor',380.00,'2026-10-16'),(15,'APAC','Headset',85.00,'2026-10-29'),
  (16,'APAC','Laptop',1115.00,'2026-11-06'),(17,'APAC','Dock',160.00,'2026-11-15'),(18,'APAC','Monitor',388.75,'2026-11-28'),
  (19,'LATAM','Laptop',1050.00,'2026-10-09'),(20,'LATAM','Headset',80.00,'2026-10-21'),(21,'LATAM','Dock',150.25,'2026-10-30'),
  (22,'LATAM','Monitor',360.00,'2026-11-08'),(23,'LATAM','Laptop',1075.00,'2026-11-18'),(24,'LATAM','Headset',82.50,'2026-11-26');
