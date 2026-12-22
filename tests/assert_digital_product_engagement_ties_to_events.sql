{{ config(severity = 'warn') }}

-- product_views on the engagement view equals the PRODUCT_VIEW rows of the event fact, by source and account.

with

event as (

    select
          e.source_system
        , e.platform_account
        , count(*)                              as product_views
    from {{ ref('fact_digital_event') }} e
    left join {{ ref('dim_digital_property') }} p
        on p.digital_property_key = e.digital_property_key
    where e.digital_event_type_code = 'PRODUCT_VIEW'
      and (e.source_system = 'Klaviyo' or e.event_date >= p.reporting_start_date)
    group by e.source_system, e.platform_account

),

engagement as (

    select
          v.source_system
        , v.platform_account
        , sum(v.product_views)                  as product_views
    from {{ ref('v_metrics_product_engagement_daily') }} v
    group by v.source_system, v.platform_account

)

select
      coalesce(e.source_system, v.source_system) as source_system
    , coalesce(e.platform_account, v.platform_account) as platform_account
    , e.product_views                           as event_product_views
    , v.product_views                           as view_product_views
from event e
full outer join engagement v
    on v.source_system = e.source_system
    and v.platform_account = e.platform_account
where coalesce(e.product_views, 0) <> coalesce(v.product_views, 0)
