{{ config(alias = 'dim_marketing_flow') }}

select
      g.marketing_flow_key
    , g.source_system
    , g.flow_id
    , g.flow_name
    , g.flow_status
    , g.is_archived
    , g.trigger_type
    , g.send_channel
    , g.message_count
    , g.tag_names
    , g.flow_created_datetime_utc
    , g.flow_updated_datetime_utc
    , g.etl_insert_datetime
from {{ ref('v_dim_marketing_flow_current') }} as g
