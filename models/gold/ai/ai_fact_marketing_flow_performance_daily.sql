{{ config(alias = 'fact_marketing_flow_performance_daily') }}

select
    g.*
from {{ ref('fact_marketing_flow_performance_daily') }} as g
