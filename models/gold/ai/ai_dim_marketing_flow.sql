{{ config(alias = 'dim_marketing_flow') }}

select
    g.*
from {{ ref('dim_marketing_flow') }} as g
