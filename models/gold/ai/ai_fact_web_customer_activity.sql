{{ config(alias = 'fact_web_customer_activity') }}

select
      g.customer_key
    , g.first_order_date_key
    , g.last_order_date_key
    , g.source_system
    , g.store_code
    , g.bigcommerce_customer_id
    , g.customer_email
    , g.first_order_date
    , g.last_order_date
    , g.days_since_last_order
    , g.sale_order_count
    , g.sale_order_count_365d
    , g.is_repeat_customer
    , g.units_ordered
    , g.lifetime_net_merchandise_amount
    , g.lifetime_net_merchandise_amount_usd
    , g.net_merchandise_amount_usd_365d
    , g.record_source_table
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('fact_web_customer_activity') }} as g
