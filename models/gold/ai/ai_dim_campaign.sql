{{ config(alias = 'dim_campaign') }}

select
      g.campaign_key
    , g.source_system
    , g.campaign_id
    , g.campaign_name
    , g.campaign_status
    , g.is_archived
    , g.send_channel
    , g.message_count
    , g.is_ab_test
    , g.subject_line
    , g.preview_text
    , g.from_email
    , g.from_label
    , g.send_datetime_utc
    , g.scheduled_datetime_utc
    , g.send_strategy_method
    , g.is_smart_sending
    , g.is_utm_tracking_added
    , g.included_audience_ids
    , g.included_audience_names
    , g.included_audiences
    , g.excluded_audience_ids
    , g.excluded_audience_names
    , g.excluded_audiences
    , g.tag_names
    , g.campaign_created_datetime_utc
    , g.campaign_updated_datetime_utc
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('dim_campaign') }} as g
