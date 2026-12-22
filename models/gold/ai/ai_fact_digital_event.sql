{{ config(alias = 'fact_digital_event') }}

select
      g.digital_event_key
    , g.source_system
    , g.platform_account
    , g.business_line
    , g.source_event_id
    , g.marketing_event_key
    , g.digital_property_key
    , g.store_code
    , g.sales_channel_key
    , g.digital_event_type_key
    , g.digital_event_type_code
    , g.source_event_name
    , g.event_date
    , g.event_date_key
    , g.event_datetime_utc
    , g.digital_session_key
    , g.digital_visitor_key
    , g.ga_session_number
    , g.is_consent_denied_flag
    , g.is_entrance_flag
    , g.marketing_profile_key
    , g.customer_key
    , g.traffic_source_key
    , g.page_host
    , g.page_path
    , g.page_type
    , g.is_storefront_host_flag
    , g.search_term
    , g.link_domain
    , g.form_id
    , g.catalog_document_id
    , g.catalog_page_number
    , g.bigcommerce_product_key as web_product_key
    , g.product_key
    , g.product_resolution_method
    , g.source_item_id
    , g.item_list_name
    , g.item_count
    , g.item_quantity
    , g.event_value
    , g.currency_code
    , g.ga4_transaction_id
    , g.digital_order_key
    , g.engagement_time_msec
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('fact_digital_event') }} as g
