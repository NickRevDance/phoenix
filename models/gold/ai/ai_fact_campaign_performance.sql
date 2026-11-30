{{ config(alias = 'fact_campaign_performance') }}

select
    g.*
from {{ ref('fact_campaign_performance') }} as g
