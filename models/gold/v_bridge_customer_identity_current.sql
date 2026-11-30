{{ config(materialized = 'view') }}

select
    b.* except
        (
              effective_start_datetime
            , effective_end_datetime
            , version_number
            , is_current_row
            , scd_change_reason
            , identity_change_hash
            , row_hash
            , etl_update_datetime
        )
from {{ ref('bridge_customer_identity') }} b
where b.is_current_row = 1
