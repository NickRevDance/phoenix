{{ config(severity = 'warn') }}

-- Linked sale orders with no D365 order in gold more than 3 days after the order.

select
      o.digital_order_key
    , o.platform_account
    , o.bigcommerce_order_id
    , o.d365_sales_order_id
    , o.order_date
from {{ ref('fact_digital_order') }} o
where o.order_match_status = 'MATCHED'
  and o.is_sale_order_flag
  and o.invoice_status = 'NOT_APPLICABLE'
  and o.order_date < date_sub(to_date(from_utc_timestamp(current_timestamp(), 'America/Chicago')), 3)
