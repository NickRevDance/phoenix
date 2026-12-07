{{ config(alias = 'dim_audience') }}

select
      g.audience_key
    , g.source_system
    , g.audience_type
    , g.audience_id
    , g.audience_name
    , g.segment_definition
    , g.tag_names
    , g.current_member_count
    , g.is_source_deleted_flag
    , g.audience_created_datetime_utc
    , g.audience_updated_datetime_utc
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('dim_audience') }} as g
