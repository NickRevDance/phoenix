{{ config(alias = 'fact_digital_order') }}

select
      g.digital_order_key
    , g.source_system
    , g.platform_account
    , g.business_line
    , g.digital_property_key
    , g.store_code
    , g.ga4_transaction_id
    , g.attribution_model
    , g.purchase_event_key
    , g.purchase_event_count
    , g.digital_session_key
    , g.digital_visitor_key
    , g.purchase_date
    , g.purchase_date_key
    , g.purchase_datetime_utc
    , g.traffic_source_key
    , g.marketing_channel_key
    , g.campaign_key
    , g.marketing_message_key
    , g.device_category
    , g.landing_page_type
    , g.order_match_status
    , g.bigcommerce_order_key as web_order_key
    , g.bigcommerce_order_id
    , g.order_date
    , g.order_date_key
    , g.is_sale_order_flag
    , g.is_web_checkout_flag
    , g.is_first_web_checkout_flag
    , g.order_status
    , g.customer_key
    , g.bigcommerce_customer_key as web_customer_key
    , g.sales_channel_key
    , g.d365_sales_order_id
    , g.ga4_reported_revenue
    , g.ga4_currency_code
    , g.ga4_reported_revenue_usd
    , g.ga4_item_quantity
    , g.net_merchandise_amount_usd
    , g.units_ordered
    , g.ordered_net_sales_usd
    , g.invoiced_net_sales_usd
    , g.linked_return_value_usd
    , g.open_order_value_usd
    , g.invoice_status
    , g.first_invoice_date
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('fact_digital_order') }} as g
