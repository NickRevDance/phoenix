{{ config(alias = 'fact_marketing_flow_status_daily') }}

select
      g.marketing_flow_key
    , g.snapshot_date_key
    , g.source_system
    , g.snapshot_date
    , g.flow_id
    , g.flow_name
    , g.flow_status
    , g.is_archived
    , g.trigger_type
    , g.is_live
    , g.prior_flow_status
    , g.is_status_changed
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('fact_marketing_flow_status_daily') }} as g
