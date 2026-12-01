{{ config(alias = 'fact_web_order_line_discount') }}

select
      g.bigcommerce_order_line_discount_key as web_order_line_discount_key
    , g.bigcommerce_order_line_key as web_order_line_key
    , g.bigcommerce_order_key as web_order_key
    , g.promotion_key
    , g.customer_key
    , g.bigcommerce_variant_key as product_listing_key
    , g.product_key
    , g.sales_channel_key
    , g.order_date_key
    , g.source_system
    , g.store_code
    , g.bigcommerce_order_id
    , g.bigcommerce_order_line_id
    , g.bigcommerce_discount_id
    , g.order_date
    , g.is_sale_order
    , g.discount_name
    , g.coupon_code
    , g.discount_target
    , g.is_coupon_discount
    , g.currency_code
    , g.fx_rate_to_usd
    , g.discount_amount
    , g.discount_amount_usd
    , g.record_source_table
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('fact_bigcommerce_order_line_discount') }} as g
