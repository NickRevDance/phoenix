{{ config(alias = 'fact_klaviyo_event') }}

select
    g.*
from {{ ref('fact_klaviyo_event') }} as g
