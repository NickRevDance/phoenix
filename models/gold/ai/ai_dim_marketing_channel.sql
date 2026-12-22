{{ config(alias = 'dim_marketing_channel') }}

select
      g.marketing_channel_key
    , g.marketing_channel_code
    , g.marketing_channel_name
    , g.channel_group
    , g.is_paid
    , g.sort_order
    , g.source_system
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('dim_marketing_channel') }} as g
