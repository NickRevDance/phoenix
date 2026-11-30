{{ config(alias = 'fact_audience_size_daily') }}

select
    g.*
from {{ ref('fact_audience_size_daily') }} as g
