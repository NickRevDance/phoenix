{{ config(alias = 'fact_marketing_event') }}

select
    g.*
from {{ ref('fact_marketing_event') }} as g
