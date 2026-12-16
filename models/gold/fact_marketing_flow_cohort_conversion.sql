-- Flow recipients judged on eventual purchase: D365 orders by the customer the profile resolves to, 90 and 180 days
-- after their first message from the flow in the cohort month (EDW-113), not Klaviyo's attribution window. Dated by
-- order date. An unresolved recipient can't convert, so read the rates beside the resolved counts.

with

receipt as (

    select
          e.platform_account
        , e.marketing_flow_key
        , e.flow_id
        , e.marketing_profile_key
        , date_trunc('month', e.event_date)                                     as cohort_month
        , min(e.event_date)                                                     as first_received_date
        , count(*)                                                              as receipts
    from {{ ref('fact_marketing_event') }} e
    where e.credited_message_type = 'flow'
      and e.message_event_type = 'received'
      and e.flow_id is not null
    group by e.platform_account, e.marketing_flow_key, e.flow_id, e.marketing_profile_key, date_trunc('month', e.event_date)

),

recipient as (

    select
          r.*
        , nullif(p.customer_key, {{ unknown_member_key() }})                    as customer_key
    from receipt r
    left join {{ ref('dim_marketing_profile') }} p
        on p.marketing_profile_key = r.marketing_profile_key

),

-- an order counts once it holds an invoiced purchase line (FACT_CUSTOMER_PERIOD 4.2): a sales order line with a positive
-- quantity, not a return, not on a replacement order, not intercompany, on any channel. is_cancelled_flag is not used:
-- D365 stamps the cancel quantity on shipped lines too when the rest of an order is cancelled.
invoiced as (

    select
          i.order_id
        , sum(i.net_sales_amount_usd)                                           as invoiced_net_sales_usd
    from {{ ref('fact_sales_invoice') }} i
    where i.order_id is not null
    group by i.order_id
    having count_if(
            i.invoice_type = 'Sales Order'
        and i.invoiced_qty > 0
        and not i.is_return_flag
        and not coalesce(i.is_replacement_order_flag, false)
        and not i.is_intercompany_flag
    ) > 0

),

-- customer and order date come from the order, whose date is the Central business date
sales_order as (

    select
          o.order_id
        , min_by(o.customer_key, o.order_line_number)                           as customer_key
        , min(o.order_date)                                                     as order_date
    from {{ ref('fact_orders_returns') }} o
    where not o.is_return_flag
    group by o.order_id

),

d365_order as (

    select
          so.customer_key
        , so.order_date
        , i.invoiced_net_sales_usd
    from sales_order so
    inner join invoiced i
        on i.order_id = so.order_id
    where so.customer_key <> {{ unknown_member_key() }}

),

recipient_outcome as (

    select
          r.platform_account
        , r.marketing_flow_key
        , r.flow_id
        , r.cohort_month
        , r.marketing_profile_key
        , r.receipts
        , r.customer_key is not null                                            as is_resolved
        , max(case when o.order_date <= date_add(r.first_received_date, 90) then 1 else 0 end)   as converted_90d
        , max(case when o.order_date <= date_add(r.first_received_date, 180) then 1 else 0 end)  as converted_180d
        , sum(case when o.order_date <= date_add(r.first_received_date, 90) then o.invoiced_net_sales_usd end)  as revenue_90d_usd
        , sum(case when o.order_date <= date_add(r.first_received_date, 180) then o.invoiced_net_sales_usd end) as revenue_180d_usd
    from recipient r
    left join d365_order o
        on o.customer_key = r.customer_key
        and o.order_date > r.first_received_date
        and o.order_date <= date_add(r.first_received_date, 180)
    group by r.platform_account, r.marketing_flow_key, r.flow_id, r.cohort_month, r.marketing_profile_key, r.receipts, r.customer_key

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
        , r.platform_account
        , r.flow_id
        , f.flow_name
        , cast(r.cohort_month as date)                                          as cohort_month
        , cast(date_format(r.cohort_month, 'yyyyMMdd') as int)                  as cohort_month_date_key
        , count(*)                                                              as recipients
        , count_if(r.is_resolved)                                               as resolved_recipients
        , sum(r.receipts)                                                       as receipts
        , coalesce(sum(case when r.is_resolved then r.receipts end), 0)         as resolved_receipts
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
    group by r.platform_account, r.marketing_flow_key, r.flow_id, f.flow_name, r.cohort_month

)

select * from final
