{{ config(materialized = 'table') }}

-- One row per GA4 purchase transaction, linked to its storefront order on store and order number and through that to
-- the D365 order's outcome. GA4's revenue is a platform value, never order value.

{%- set pending_days = 3 %}

with

purchase_event as (

    select e.*
    from {{ ref('fact_digital_event') }} e
    where e.source_system = 'GA4'
      and e.digital_event_type_code = 'PURCHASE'
      and e.ga4_transaction_id is not null

),

-- the earliest purchase event owns the transaction
purchase as (

    select
          pe.*
        , count(*) over (partition by pe.digital_order_key)                     as purchase_event_count
    from purchase_event pe
    qualify row_number() over (
        partition by pe.digital_order_key
        order by pe.event_datetime_utc, pe.digital_event_key
    ) = 1

),

web_order as (

    select
          o.*
        , lower(trim(o.order_source)) in ('www', 'iphone', 'android', 'ipad')   as is_web_checkout_flag
    from {{ ref('fact_web_order') }} o

),

store_newest as (

    select
          o.store_code
        , max(o.order_created_datetime_utc)                                     as newest_order_datetime_utc
    from web_order o
    group by o.store_code

),

linked as (

    select
          p.*
        , s.purchase_revenue                                                    as ga4_reported_revenue
        , s.currency_code                                                       as ga4_currency_code
        , s.purchase_revenue_in_usd                                             as ga4_reported_revenue_usd
        , s.total_item_quantity                                                 as ga4_item_quantity
        , w.bigcommerce_order_key
        , w.bigcommerce_order_id
        , w.order_date                                                          as web_order_date
        , w.is_sale_order
        , w.is_web_checkout_flag
        , w.is_first_order
        , w.order_status
        , w.customer_key                                                        as bigcommerce_customer_key
        , w.sales_channel_key                                                   as web_sales_channel_key
        , nullif(trim(w.d365_sales_order_id), '')                               as d365_sales_order_id
        , w.net_merchandise_amount_usd
        , w.units_ordered
        , case
            when w.bigcommerce_order_key is not null then 'MATCHED'
            when p.ga4_transaction_id rlike '^[0-9]+$'
             and p.event_datetime_utc > n.newest_order_datetime_utc - interval {{ pending_days }} days then 'PENDING'
            else 'NO_STOREFRONT_ORDER'
          end                                                                   as order_match_status
    from purchase p
    inner join {{ ref('silver_ga4_events') }} s
        on s.digital_event_key = p.digital_event_key
    left join web_order w
        on w.store_code = p.store_code
        and p.ga4_transaction_id rlike '^[0-9]+$'
        and w.bigcommerce_order_id = try_cast(p.ga4_transaction_id as bigint)
    left join store_newest n
        on n.store_code = p.store_code

),

-- D365 outcome, on the definitions of fact_marketing_attribution
d365_order as (

    select
          o.order_id
        , min_by(o.customer_key, o.order_line_number)                           as customer_key
        , {{ amount('sum(o.net_line_amount_usd)') }}                            as ordered_net_sales_usd
        , {{ amount('sum(o.open_line_amount_usd)') }}                           as open_order_value_usd
        , sum(coalesce(o.open_qty, 0))                                          as open_qty
    from {{ ref('fact_orders_returns') }} o
    inner join (select distinct l.d365_sales_order_id from linked l where l.d365_sales_order_id is not null) k
        on k.d365_sales_order_id = o.order_id
    where not o.is_return_flag
    group by o.order_id

),

invoiced as (

    select
          i.order_id
        , {{ amount('sum(i.net_sales_amount_usd)') }}                           as invoiced_net_sales_usd
        , min(i.invoice_date)                                                   as first_invoice_date
    from {{ ref('fact_sales_invoice') }} i
    where i.order_id is not null
    group by i.order_id

),

return_order as (

    select
          r.order_id                                                            as return_order_id
        , max(r.original_order_id)                                              as original_order_id
    from {{ ref('fact_orders_returns') }} r
    where r.is_return_flag
      and nullif(trim(r.original_order_id), '') is not null
    group by r.order_id

),

linked_return as (

    select
          r.original_order_id
        , {{ amount('sum(i.invoiced_net_sales_usd)') }}                         as linked_return_value_usd
    from return_order r
    inner join invoiced i
        on i.order_id = r.return_order_id
    group by r.original_order_id

)

select
      l.digital_order_key
    , 'GA4'                                                                     as source_system
    , l.platform_account
    , l.business_line
    , l.digital_property_key
    , l.store_code
    , l.ga4_transaction_id
    , 'GA4_SESSION_LAST_CLICK'                                                  as attribution_model
    , l.digital_event_key                                                       as purchase_event_key
    , cast(l.purchase_event_count as int)                                       as purchase_event_count
    , l.digital_session_key
    , l.digital_visitor_key
    , l.event_date                                                              as purchase_date
    , l.event_date_key                                                          as purchase_date_key
    , l.event_datetime_utc                                                      as purchase_datetime_utc
    , coalesce(b.traffic_source_key, l.traffic_source_key)                      as traffic_source_key
    , coalesce(ts.marketing_channel_key, {{ unknown_member_key() }})            as marketing_channel_key
    , coalesce(ts.campaign_key, {{ unknown_member_key() }})                     as campaign_key
    , coalesce(ts.marketing_message_key, {{ unknown_member_key() }})            as marketing_message_key
    , b.device_category
    , b.landing_page_type
    , l.order_match_status
    , coalesce(l.bigcommerce_order_key, {{ unknown_member_key() }})             as bigcommerce_order_key
    , l.bigcommerce_order_id
    , coalesce(l.web_order_date, l.event_date)                                  as order_date
    , cast(date_format(coalesce(l.web_order_date, l.event_date), 'yyyyMMdd') as int) as order_date_key
    , l.is_sale_order                                                           as is_sale_order_flag
    , l.is_web_checkout_flag
    -- the first order of any kind until EDW-220 PR B makes it the first web checkout
    , l.is_first_order                                                          as is_first_web_checkout_flag
    , l.order_status
    , coalesce(o.customer_key, {{ unknown_member_key() }})                      as customer_key
    , coalesce(l.bigcommerce_customer_key, {{ unknown_member_key() }})          as bigcommerce_customer_key
    , coalesce(l.web_sales_channel_key, {{ unknown_member_key() }})             as sales_channel_key
    , l.d365_sales_order_id
    , l.ga4_reported_revenue
    , l.ga4_currency_code
    , l.ga4_reported_revenue_usd
    , l.ga4_item_quantity
    , l.net_merchandise_amount_usd
    , l.units_ordered
    , o.ordered_net_sales_usd
    , i.invoiced_net_sales_usd
    , lr.linked_return_value_usd
    , o.open_order_value_usd
    , case
        when o.order_id is null then 'NOT_APPLICABLE'
        when i.first_invoice_date is null then 'NOT_INVOICED'
        when o.open_qty > 0 then 'PART_INVOICED'
        else 'INVOICED'
      end                                                                       as invoice_status
    , i.first_invoice_date
    , 'fact_digital_event, fact_web_order'                                      as record_source_table
    , {{ audit_columns() }}
from linked l
left join {{ ref('fact_digital_session_base') }} b
    on b.digital_session_key = l.digital_session_key
left join {{ ref('dim_digital_traffic_source') }} ts
    on ts.traffic_source_key = coalesce(b.traffic_source_key, l.traffic_source_key)
left join d365_order o
    on o.order_id = l.d365_sales_order_id
left join invoiced i
    on i.order_id = o.order_id
left join linked_return lr
    on lr.original_order_id = o.order_id
