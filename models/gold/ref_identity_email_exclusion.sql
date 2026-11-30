{{ config(materialized = 'table') }}

with seed_typed as (

    select
          lower(trim(s.email_domain))         as email_domain
        , nullif(trim(s.exclusion_reason), '') as exclusion_reason
        , cast(s.is_active as int)             as is_active
    from {{ ref('identity_email_exclusion') }} s

)

select
      t.email_domain
    , t.exclusion_reason
    , t.is_active
    , 'identity_email_exclusion' as record_source
    , current_timestamp() as etl_insert_datetime
    , current_timestamp() as etl_update_datetime
from seed_typed t
