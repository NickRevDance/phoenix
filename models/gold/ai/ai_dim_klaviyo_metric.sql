{{ config(alias = 'dim_klaviyo_metric') }}

select
    g.*
from {{ ref('dim_klaviyo_metric') }} as g
