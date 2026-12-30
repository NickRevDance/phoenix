{{ config(severity = 'warn') }}

-- EDW-223 (D44): a claim excluded as ORDER_NOT_FOUND whose order id has invoice lines. The order is missing from
-- fact_orders_returns and invoiced all the same, so the exclusion would be hiding real sales.

select
      f.marketing_attribution_key
    , f.d365_sales_order_id
    , f.conversion_event_date
from {{ ref('fact_marketing_attribution') }} f
where f.exclusion_reason = 'ORDER_NOT_FOUND'
  and exists (
        select 1
        from {{ ref('fact_sales_invoice') }} i
        where i.order_id = f.d365_sales_order_id
      )