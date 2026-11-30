{{ config(alias = 'dim_klaviyo_flow_message') }}

select
    g.*
from {{ ref('dim_klaviyo_flow_message') }} as g
