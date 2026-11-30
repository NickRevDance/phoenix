{{ config(alias = 'dim_marketing_flow_message') }}

select
    g.*
from {{ ref('dim_marketing_flow_message') }} as g
