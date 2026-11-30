{{ config(alias = 'dim_klaviyo_audience') }}

select
    g.*
from {{ ref('dim_klaviyo_audience') }} as g
