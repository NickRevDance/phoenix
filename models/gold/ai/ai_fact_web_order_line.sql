{{ config(alias = 'fact_web_order_line') }}

select
      g.bigcommerce_order_line_key as web_order_line_key
    , g.bigcommerce_order_key as web_order_key
    , g.customer_key
    , g.bigcommerce_variant_key as product_listing_key
    , g.product_key
    , g.sales_channel_key
    , g.order_date_key
    , g.source_system
    , g.store_code
    , g.bigcommerce_order_id
    , g.bigcommerce_order_line_id
    , g.bigcommerce_product_id
    , g.bigcommerce_variant_id
    , g.d365_sales_order_id
    , g.order_date
    , g.order_status
    , g.is_sale_order
    , g.is_first_order
    , g.sku
    , g.product_name
    , g.size
    , g.color
    , g.is_customized
    , g.customization_text
    , g.roster_text
    , g.estimated_ship_date_text
    , g.discount_names
    , g.quantity
    , g.quantity_shipped
    , g.quantity_refunded
    , g.is_refunded
    , g.currency_code
    , g.fx_rate_to_usd
    , g.unit_price
    , g.gross_line_amount
    , g.line_discount_amount
    , g.line_coupon_discount_amount
    , g.line_order_discount_amount
    , g.net_line_amount
    , g.line_tax_amount
    , g.refunded_line_amount
    , g.gross_line_amount_usd
    , g.line_discount_amount_usd
    , g.net_line_amount_usd
    , g.record_source_table
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('fact_bigcommerce_order_line') }} as g
