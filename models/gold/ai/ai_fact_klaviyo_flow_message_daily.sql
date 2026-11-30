{{ config(alias = 'fact_klaviyo_flow_message_daily') }}

select
    g.*
from {{ ref('fact_klaviyo_flow_message_daily') }} as g
