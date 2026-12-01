{{ config(alias = 'fact_audience_size_daily') }}

select
      g.audience_key
    , g.snapshot_date_key
    , g.source_system
    , g.snapshot_date
    , g.audience_type
    , g.audience_id
    , g.audience_name
    , g.member_count
    , g.prior_member_count
    , g.net_member_change
    , g.members_added
    , g.members_removed
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('fact_audience_size_daily') }} as g
