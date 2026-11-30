{{ config(alias = 'dim_campaign') }}

select
    g.*
from {{ ref('dim_campaign') }} as g
