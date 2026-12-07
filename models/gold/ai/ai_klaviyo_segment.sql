{{ config(alias = 'klaviyo_segment') }}

select
    s.* except (_fivetran_deleted)
from {{ ref('silver_klaviyo_segment') }} as s
where not coalesce(s._fivetran_deleted, false)
