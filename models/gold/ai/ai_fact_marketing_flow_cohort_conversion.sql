{{ config(alias = 'fact_marketing_flow_cohort_conversion') }}

select
    g.*
from {{ ref('fact_marketing_flow_cohort_conversion') }} as g
