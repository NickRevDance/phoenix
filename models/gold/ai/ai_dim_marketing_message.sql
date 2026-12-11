{{ config(alias = 'dim_marketing_message') }}

select
      g.marketing_message_key
    , g.source_system
    , g.message_type
    , g.platform_account
    , g.klaviyo_campaign_id
    , g.flow_message_id
    , g.flow_action_id
    , g.marketing_flow_key
    , g.flow_id
    , g.campaign_key
    , g.message_name
    , g.message_status
    , g.message_purpose
    , g.journey_stage
    , g.send_channel
    , g.is_archived
    , g.variant_count
    , g.is_ab_test
    , g.subject_line
    , g.preview_text
    , g.from_label
    , g.send_datetime_utc
    , g.send_date_key
    , g.scheduled_datetime_utc
    , g.send_strategy_method
    , g.is_smart_sending
    , g.is_utm_tracking_added
    , g.tag_names
    , g.is_test_send
    , g.is_internal_audience_only
    , g.exclude_from_reporting
    , g.exclusion_reason
    , g.message_created_datetime_utc
    , g.message_updated_datetime_utc
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('dim_marketing_message') }} as g
