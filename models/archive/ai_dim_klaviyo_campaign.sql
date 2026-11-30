{{ config(alias = 'dim_klaviyo_campaign') }}

select
    g.*
from {{ ref('dim_klaviyo_campaign') }} as g
