{{ config(severity = 'warn') }}

-- A GA4 purchase linked to an order that is not a web checkout: a call center copy on the store.

select
      o.digital_order_key
    , o.platform_account
    , o.bigcommerce_order_id
    , o.order_date
from {{ ref('fact_digital_order') }} o
where o.order_match_status = 'MATCHED'
  and not coalesce(o.is_web_checkout_flag, false)
