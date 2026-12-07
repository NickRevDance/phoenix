{{ config(alias = 'klaviyo_list') }}

select
    s.* except (_fivetran_deleted)
from {{ ref('silver_klaviyo_list') }} as s
where not coalesce(s._fivetran_deleted, false)
