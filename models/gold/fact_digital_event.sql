{{ config(materialized = 'view') }}

-- One row per digital event: GA4 events (merged) and Klaviyo onsite events (replaced each build). The two sources see
-- overlapping activity, so no measure sums across source_system.

{%- set event_columns = [
    'digital_event_key', 'source_system', 'platform_account', 'business_line', 'source_event_id',
    'marketing_event_key', 'digital_property_key', 'store_code', 'sales_channel_key', 'digital_event_type_key',
    'digital_event_type_code', 'source_event_name', 'event_date', 'event_date_key', 'event_datetime_utc',
    'digital_session_key', 'digital_visitor_key', 'user_pseudo_id', 'ga_session_id', 'ga_session_number',
    'is_consent_denied_flag', 'is_entrance_flag', 'marketing_profile_key', 'customer_key', 'traffic_source_key',
    'page_host', 'page_path', 'page_type', 'is_storefront_host_flag', 'search_term', 'link_domain', 'form_id',
    'catalog_document_id', 'catalog_page_number', 'bigcommerce_product_key', 'product_key',
    'product_resolution_method', 'source_item_id', 'item_list_name', 'item_count', 'item_quantity', 'event_value',
    'currency_code', 'ga4_transaction_id', 'digital_order_key', 'engagement_time_msec', 'record_source_table',
    'etl_insert_datetime', 'etl_update_datetime'
] %}

select
    {%- for c in event_columns %}
    {{ '  ' if loop.first else ', ' }}g.{{ c }}
    {%- endfor %}
from {{ ref('fact_digital_event_ga4') }} g
union all
select
    {%- for c in event_columns %}
    {{ '  ' if loop.first else ', ' }}k.{{ c }}
    {%- endfor %}
from {{ ref('fact_digital_event_klaviyo') }} k
