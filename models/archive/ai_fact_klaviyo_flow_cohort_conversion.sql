{{ config(alias = 'fact_klaviyo_flow_cohort_conversion') }}

select
    g.*
from {{ ref('fact_klaviyo_flow_cohort_conversion') }} as g
