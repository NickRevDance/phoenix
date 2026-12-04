{{ config(alias = 'fact_marketing_event') }}

select
      g.marketing_event_key
    , g.source_system
    , g.event_id
    , g.event_uuid
    , g.marketing_event_type_key
    , g.metric_id
    , g.metric_name
    , g.metric_integration_name
    , g.message_event_type
    , g.message_channel
    , g.is_conversion_event
    , g.marketing_profile_key
    , g.profile_id
    , g.event_date_key
    , g.event_date
    , g.event_datetime_utc
    , g.event_datetime_local
    , g.credited_message_type
    , g.campaign_key
    , g.campaign_id
    , g.marketing_flow_message_key
    , g.flow_message_id
    , g.marketing_flow_key
    , g.flow_id
    , g.is_attributed_event
    , g.attributed_event_id
    , g.event_value
    , g.conversion_value
    , g.currency_code
    , g.d365_sales_order_id
    , g.bigcommerce_order_id
    , g.customer_code
    , g.sales_origin
    , g.item_count
    , g.event_items
    , g.email_domain
    , g.inbox_provider
    , g.bounce_type
    , g.bounce_category
    , g.is_machine_open
    , g.is_bot_click
    , g.utm_source
    , g.utm_medium
    , g.utm_campaign
    , g.utm_content
    , g.utm_term
    , g.page_url
    , g.form_id
    , g.list_id
    , g.audience_ids
    , g.source_synced_datetime
    , g.record_source_table
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('fact_marketing_event') }} as g
