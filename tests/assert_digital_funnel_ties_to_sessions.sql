{{ config(severity = 'warn') }}

-- The funnel view holds every STOREFRONT session from the property's reporting start, and its linked orders are the
-- MATCHED order link rows those sessions own.

with

reported_session as (

    select
          s.digital_session_key
        , s.platform_account
    from {{ ref('fact_digital_session') }} s
    inner join {{ ref('dim_digital_property') }} p
        on p.digital_property_key = s.digital_property_key
    where s.session_scope = 'STOREFRONT'
      and s.session_date >= p.reporting_start_date

),

session_total as (

    select r.platform_account, count(*) as sessions
    from reported_session r
    group by r.platform_account

),

order_total as (

    select r.platform_account, count(*) as linked_orders
    from {{ ref('fact_digital_order') }} o
    inner join reported_session r
        on r.digital_session_key = o.digital_session_key
    where o.order_match_status = 'MATCHED'
    group by r.platform_account

),

funnel as (

    select
          f.platform_account
        , sum(f.sessions)                       as sessions
        , sum(f.linked_orders)                  as linked_orders
    from {{ ref('v_metrics_digital_funnel_daily') }} f
    group by f.platform_account

)

select
      coalesce(s.platform_account, f.platform_account) as platform_account
    , s.sessions
    , f.sessions                                as funnel_sessions
    , o.linked_orders
    , f.linked_orders                           as funnel_linked_orders
from session_total s
full outer join funnel f
    on f.platform_account = s.platform_account
left join order_total o
    on o.platform_account = s.platform_account
where s.sessions is distinct from f.sessions
   or coalesce(o.linked_orders, 0) <> coalesce(f.linked_orders, 0)
