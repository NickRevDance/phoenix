{{ config(alias = 'fact_marketing_flow_cohort_conversion') }}

select
      g.marketing_flow_cohort_key
    , g.marketing_flow_key
    , g.cohort_month_date_key
    , g.source_system
    , g.flow_id
    , g.flow_name
    , g.cohort_month
    , g.recipients
    , g.converted_90d
    , g.converted_180d
    , g.conversion_rate_90d
    , g.conversion_rate_180d
    , g.revenue_90d_usd
    , g.revenue_180d_usd
    , g.is_complete_90d
    , g.is_complete_180d
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('fact_marketing_flow_cohort_conversion') }} as g
