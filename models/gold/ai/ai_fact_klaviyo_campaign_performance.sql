{{ config(alias = 'fact_klaviyo_campaign_performance') }}

select
    g.*
from {{ ref('fact_klaviyo_campaign_performance') }} as g
