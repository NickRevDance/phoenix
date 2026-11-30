{{ config(alias = 'fact_klaviyo_audience_daily') }}

select
    g.*
from {{ ref('fact_klaviyo_audience_daily') }} as g
