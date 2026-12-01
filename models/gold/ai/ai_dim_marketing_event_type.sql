{{ config(alias = 'dim_marketing_event_type') }}

select
      g.marketing_event_type_key
    , g.source_system
    , g.metric_id
    , g.metric_name
    , g.integration_name
    , g.integration_category
    , g.message_event_type
    , g.message_channel
    , g.is_conversion_metric
    , g.metric_created_datetime_utc
    , g.metric_updated_datetime_utc
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('dim_marketing_event_type') }} as g
