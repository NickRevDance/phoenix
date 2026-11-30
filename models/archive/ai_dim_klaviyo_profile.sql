{{ config(alias = 'dim_klaviyo_profile') }}

select
    g.*
from {{ ref('dim_klaviyo_profile') }} as g
