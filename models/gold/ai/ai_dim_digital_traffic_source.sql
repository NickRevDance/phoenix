{{ config(alias = 'dim_digital_traffic_source') }}

select
      g.traffic_source_key
    , g.platform_account
    , g.source
    , g.medium
    , g.campaign_value
    , g.campaign_value_display
    , g.ga4_default_channel_group
    , g.marketing_channel_key
    , g.marketing_channel_code
    , g.campaign_key
    , g.campaign_id
    , g.campaign_link_method
    , g.marketing_message_key
    , g.paid_platform
    , g.tagging_status
    , g.first_seen_date
    , g.last_seen_date
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('dim_digital_traffic_source') }} as g
