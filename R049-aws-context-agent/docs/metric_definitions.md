# Metric definitions: Kaer Morhen Potion Supply

Owner: Finance analytics. These are the official definitions for every revenue report. When a
question uses one of these terms, use the definition here, not a general-purpose meaning.

## Fiscal calendar

Our fiscal year starts on 1 February. Fiscal quarters are:

* Q1: 1 February to 30 April
* Q2: 1 May to 31 July
* Q3: 1 August to 31 October
* Q4: 1 November to 31 January

"Last quarter" means the most recent fiscal quarter that has fully ended before the reporting
date. The reporting date is the date the question is asked. Example: on 8 December 2026, last
quarter is fiscal Q3, 1 August 2026 to 31 October 2026.

## Active customer

An active customer is a customer who has at least one order with status `completed` in the
90 days up to and including the reporting date, and who is not an internal test account.

* Internal test accounts have `is_test_account = true` in the `customers` table. They are never
  active and never count toward revenue.
* Activity is measured at the reporting date, not during the quarter being reported. A customer
  who bought in August but has not bought since is not active in December.

## Net revenue

Net revenue is gross revenue minus refunds minus tax:

net revenue = sum(`gross_amount`) - sum(`refund_amount`) - sum(`tax_amount`)

* Use orders with status `completed` or `refunded`. Orders with status `cancelled` are excluded.
* `gross_amount` already includes tax. `refund_amount` is the amount paid back to the customer.
* Report in US dollars, rounded to two decimals.

## Source tables

* `r049_shop.orders`: one row per order (`order_id`, `customer_id`, `order_date`, `status`,
  `gross_amount`, `tax_amount`, `refund_amount`).
* `r049_shop.customers`: one row per customer (`customer_id`, `customer_name`, `city`,
  `is_test_account`).

"Net revenue from active customers last quarter" therefore means: take the orders of last
quarter, keep only the orders of customers who are active on the reporting date, and apply the
net revenue formula.
