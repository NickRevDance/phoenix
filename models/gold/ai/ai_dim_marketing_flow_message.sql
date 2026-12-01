{{ config(alias = 'dim_marketing_flow_message') }}

select
      g.marketing_flow_message_key
    , g.source_system
    , g.flow_message_id
    , g.flow_message_name
    , g.send_channel
    , g.marketing_flow_key
    , g.flow_id
    , g.flow_name
    , g.flow_status
    , g.flow_trigger_type
    , g.flow_action_id
    , g.flow_action_type
    , g.flow_action_status
    , g.is_transactional
    , g.is_smart_sending
    , g.subject_line
    , g.preview_text
    , g.from_email
    , g.from_label
    , g.utm_source
    , g.utm_medium
    , g.utm_campaign
    , g.utm_content
    , g.utm_term
    , g.flow_message_created_datetime_utc
    , g.flow_message_updated_datetime_utc
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('dim_marketing_flow_message') }} as g
