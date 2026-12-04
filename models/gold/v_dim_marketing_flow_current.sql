{{ config(materialized = 'view') }}

-- Current version of each flow (is_current_row = 1), so a flow invalidated out of the source drops out.
-- The -1 unknown member is included.

select
    df.* except
        (
              effective_start_datetime
            , effective_end_datetime
            , is_current_row
            , version_number
            , scd_change_reason
            , marketing_flow_change_hash
            , row_hash
            , record_source_table
            , etl_update_datetime
        )
from {{ ref('dim_marketing_flow') }} df
where df.is_current_row = 1
