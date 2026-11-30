{{ config(alias = 'dim_audience') }}

select
    g.*
from {{ ref('dim_audience') }} as g
