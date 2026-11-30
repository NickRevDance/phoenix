{{ config(alias = 'dim_klaviyo_flow') }}

select
    g.*
from {{ ref('dim_klaviyo_flow') }} as g
