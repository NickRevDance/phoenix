{{ config(alias = 'dim_digital_event_type') }}

select
      g.digital_event_type_key
    , g.digital_event_type_code
    , g.digital_event_type_name
    , g.event_group
    , g.funnel_stage
    , g.funnel_stage_order
    , g.is_ecommerce_event_flag
    , g.sort_order
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('dim_digital_event_type') }} as g
