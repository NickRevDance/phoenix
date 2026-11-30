{{ config(alias = 'dim_marketing_event_type') }}

select
    g.*
from {{ ref('dim_marketing_event_type') }} as g
