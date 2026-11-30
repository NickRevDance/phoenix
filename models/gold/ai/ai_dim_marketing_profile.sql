{{ config(alias = 'dim_marketing_profile') }}

select
    g.*
from {{ ref('dim_marketing_profile') }} as g
