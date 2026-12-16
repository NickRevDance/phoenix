{{ config(alias = 'bridge_campaign_audience') }}

select
      g.campaign_audience_key
    , g.source_system
    , g.marketing_message_key
    , g.klaviyo_campaign_id
    , g.audience_key
    , g.audience_id
    , g.audience_type
    , g.inclusion_type
    , g.is_audience_known
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('bridge_campaign_audience') }} as g
