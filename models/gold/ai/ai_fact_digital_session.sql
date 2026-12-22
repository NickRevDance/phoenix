{{ config(alias = 'fact_digital_session') }}

select
      g.digital_session_key
    , g.source_system
    , g.platform_account
    , g.business_line
    , g.digital_property_key
    , g.store_code
    , g.sales_channel_key
    , g.digital_visitor_key
    , g.ga_session_number
    , g.is_new_visitor_flag
    , g.session_date
    , g.session_date_key
    , g.session_start_datetime_utc
    , g.session_end_datetime_utc
    , g.session_duration_seconds
    , g.is_multi_day_session_flag
    , g.session_scope
    , g.traffic_source_key
    , g.marketing_channel_key
    , g.campaign_key
    , g.marketing_message_key
    , g.session_source
    , g.session_medium
    , g.session_campaign_value
    , g.ga4_default_channel_group
    , g.session_manual_campaign_id
    , g.session_content
    , g.session_term
    , g.landing_page_host
    , g.landing_page_path
    , g.landing_page_type
    , g.landing_bigcommerce_product_key as landing_web_product_key
    , g.device_category
    , g.device_operating_system
    , g.device_browser
    , g.geo_country
    , g.geo_region
    , g.is_engaged_session_flag
    , g.engagement_time_seconds
    , g.event_count
    , g.page_view_count
    , g.has_product_list_view_flag
    , g.has_product_view_flag
    , g.has_add_to_cart_flag
    , g.has_view_cart_flag
    , g.has_begin_checkout_flag
    , g.has_add_shipping_info_flag
    , g.has_add_payment_info_flag
    , g.has_purchase_flag
    , g.has_search_flag
    , g.search_count
    , g.product_view_count
    , g.products_viewed_count
    , g.add_to_cart_count
    , g.catalog_page_view_count
    , g.product_page_view_count
    , g.category_page_view_count
    , g.cart_page_view_count
    , g.checkout_page_view_count
    , g.order_confirmation_page_view_count
    , g.account_application_page_view_count
    , g.account_application_confirmation_page_view_count
    , g.linked_order_count
    , g.linked_sale_order_count
    , g.customer_key
    , g.bigcommerce_customer_key as web_customer_key
    , g.ga4_linked_net_merchandise_usd
    , g.ga4_linked_invoiced_net_sales_usd
    , g.ga4_linked_return_value_usd
    , g.ga4_reported_revenue_usd
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('fact_digital_session') }} as g
