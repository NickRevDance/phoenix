{{ config(alias = 'bridge_campaign_recipient_audience') }}

select
      g.campaign_recipient_audience_key
    , g.source_system
    , g.marketing_message_key
    , g.klaviyo_campaign_id
    , g.marketing_profile_key
    , g.profile_id
    , g.audience_key
    , g.audience_id
    , g.audience_type
    , g.is_audience_known
    , g.source_synced_datetime
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('bridge_campaign_recipient_audience') }} as g
