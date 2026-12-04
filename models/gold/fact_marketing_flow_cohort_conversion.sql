-- Flow recipients are judged on eventual purchase (BigCommerce sale orders joined by email) 90 and
-- 180 days after their first message from the flow in the cohort month, not Klaviyo's 5-day window.

with

first_receipt as (

    select
          e.marketing_flow_key
        , e.flow_id
        , e.marketing_profile_key
        , date_trunc('month', min(e.event_date))                                as cohort_month
        , min(e.event_date)                                                     as first_received_date
    from {{ ref('fact_marketing_event') }} e
    where e.credited_message_type = 'flow'
      and e.message_event_type = 'received'
      and e.flow_id is not null
    group by e.marketing_flow_key, e.flow_id, e.marketing_profile_key, date_trunc('month', e.event_date)

),

profile as (

    select
          p.marketing_profile_key
        , p.email
    from {{ ref('dim_marketing_profile') }} p
    where p.email is not null

),

bc_order as (

    select
          o.customer_email
        , o.order_date
        , o.net_merchandise_amount_usd
    from {{ ref('fact_web_order') }} o
    where o.is_sale_order
      and o.customer_email is not null

),

recipient_outcome as (

    select
          fr.marketing_flow_key
        , fr.flow_id
        , fr.cohort_month
        , fr.marketing_profile_key
        , max(case when o.order_date <= date_add(fr.first_received_date, 90) then 1 else 0 end)   as converted_90d
        , max(case when o.order_date <= date_add(fr.first_received_date, 180) then 1 else 0 end)  as converted_180d
        , sum(case when o.order_date <= date_add(fr.first_received_date, 90) then o.net_merchandise_amount_usd end)  as revenue_90d_usd
        , sum(case when o.order_date <= date_add(fr.first_received_date, 180) then o.net_merchandise_amount_usd end) as revenue_180d_usd
    from first_receipt fr
    left join profile p
        on p.marketing_profile_key = fr.marketing_profile_key
    left join bc_order o
        on o.customer_email = p.email
        and o.order_date > fr.first_received_date
        and o.order_date <= date_add(fr.first_received_date, 180)
    group by fr.marketing_flow_key, fr.flow_id, fr.cohort_month, fr.marketing_profile_key

),

flow as (

    select f.*
    from {{ ref('v_dim_marketing_flow_current') }} f

),

final as (

    select
          xxhash64(r.flow_id, r.cohort_month)                                   as marketing_flow_cohort_key
        , r.marketing_flow_key
        , 'Klaviyo'                                                             as source_system
        , r.flow_id
        , f.flow_name
        , cast(r.cohort_month as date)                                          as cohort_month
        , cast(date_format(r.cohort_month, 'yyyyMMdd') as int)                  as cohort_month_date_key
        , count(*)                                                              as recipients
        , sum(r.converted_90d)                                                  as converted_90d
        , sum(r.converted_180d)                                                 as converted_180d
        , cast(try_divide(sum(r.converted_90d), count(*)) as decimal(18,6))     as conversion_rate_90d
        , cast(try_divide(sum(r.converted_180d), count(*)) as decimal(18,6))    as conversion_rate_180d
        , {{ amount('coalesce(sum(r.revenue_90d_usd), 0)') }}                   as revenue_90d_usd
        , {{ amount('coalesce(sum(r.revenue_180d_usd), 0)') }}                  as revenue_180d_usd
        , date_add(last_day(r.cohort_month), 90) <= current_date()              as is_complete_90d
        , date_add(last_day(r.cohort_month), 180) <= current_date()             as is_complete_180d
        , {{ audit_columns() }}
    from recipient_outcome r
    left join flow f
        on f.marketing_flow_key = r.marketing_flow_key
    group by r.marketing_flow_key, r.flow_id, f.flow_name, r.cohort_month

)

select * from final
