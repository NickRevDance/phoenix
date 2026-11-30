{{ config(materialized = 'table') }}

with seed_typed as (

    select
          trim(s.source_system)              as source_system
        , trim(s.source_identity_type)       as source_identity_type
        , trim(s.source_identity_id)         as source_identity_id
        , trim(s.master_customer_id)         as master_customer_id
        , nullif(trim(s.override_reason), '') as override_reason
        , cast(s.effective_start_date as date) as effective_start_date
        , cast(s.effective_end_date as date)   as effective_end_date
        , cast(s.is_active as int)             as is_active
    from {{ ref('customer_identity_override') }} s

)

select
      xxhash64(t.source_system, t.source_identity_type, t.source_identity_id) as customer_identity_key
    , t.source_system
    , t.source_identity_type
    , t.source_identity_id
    , t.master_customer_id
    , case when t.master_customer_id is not null then xxhash64(t.master_customer_id, 'D365') end as customer_key
    , t.override_reason
    , t.effective_start_date
    , t.effective_end_date
    , t.is_active
    , 'customer_identity_override' as record_source
    , current_timestamp() as etl_insert_datetime
    , current_timestamp() as etl_update_datetime
from seed_typed t
