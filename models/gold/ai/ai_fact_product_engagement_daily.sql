{{ config(alias = 'fact_product_engagement_daily') }}

select
      g.event_date
    , g.event_date_key
    , g.source_system
    , g.platform_account
    , g.digital_property_key
    , g.bigcommerce_product_key as web_product_key
    , g.business_line
    , g.store_code
    , g.sales_channel_key
    , g.product_name
    , g.product_sku
    , g.brand_name
    , g.style_number
    , g.fiscal_year
    , g.fiscal_quarter
    , g.fiscal_month
    , g.fiscal_year_week
    , g.fiscal_year_month_int
    , g.product_views
    , g.add_to_carts
    , g.remove_from_carts
    , g.viewers_unique_daily
    , g.known_customers_unique_daily
    , g.data_through_date
from {{ ref('v_metrics_product_engagement_daily') }} as g
