{{ config(materialized = 'view') }}

-- V_METRICS_DIGITAL_ORDER_CAPTURE_DAILY (EDW-114). How much of each store's web order book GA4 saw, by order date and
-- order source. Capture is ga4_linked_sale_orders over web_checkout_sale_orders on rated days, divided by the reader.
-- Order attributes are read live from fact_web_order; only the link comes from fact_digital_order.

with

property_freshness as (

    select
          e.digital_property_key
        , max(e.event_date)                                                     as data_through_date
    from {{ ref('fact_digital_event') }} e
    where e.source_system = 'GA4'
    group by e.digital_property_key

),

-- stores whose property sends purchase events
property as (

    select
          p.*
        , f.data_through_date
    from {{ ref('dim_digital_property') }} p
    left join property_freshness f
        on f.digital_property_key = p.digital_property_key
    where p.is_ecommerce_instrumented_flag

),

ga4_transaction as (

    select
          o.digital_order_key
        , o.store_code
        , o.bigcommerce_order_key
        , o.order_date
        , o.order_match_status
    from {{ ref('fact_digital_order') }} o

),

web_order as (

    select
          o.bigcommerce_order_key
        , o.store_code
        , o.order_date
        , coalesce(nullif(lower(trim(o.order_source)), ''), '(none)')           as order_source
        , o.is_sale_order
        , o.net_merchandise_amount_usd
        , coalesce(lower(trim(o.order_source)) in ('www', 'iphone', 'android', 'ipad'), false) as is_web_checkout_flag
    from {{ ref('fact_web_order') }} o

),

link as (

    select
          g.bigcommerce_order_key
        , count(*)                                                              as transactions
    from ga4_transaction g
    where g.order_match_status = 'MATCHED'
    group by g.bigcommerce_order_key

),

order_row as (

    select
          w.store_code
        , w.order_date
        , w.order_source
        , w.is_sale_order and w.is_web_checkout_flag                            as is_web_checkout_sale_order
        , l.bigcommerce_order_key is not null                                   as is_linked
        , not w.is_sale_order                                                   as is_not_sale
        , w.net_merchandise_amount_usd
        , coalesce(l.transactions, 0)                                           as transactions
        , 0                                                                     as unmatched
        , 0                                                                     as pending
    from web_order w
    left join link l
        on l.bigcommerce_order_key = w.bigcommerce_order_key
    where (w.is_sale_order and w.is_web_checkout_flag)
       or l.bigcommerce_order_key is not null

    union all

    -- a transaction with no storefront order, dated by the purchase
    select
          g.store_code
        , g.order_date
        , '(none)'
        , false
        , false
        , false
        , cast(null as decimal(38,6))
        , 1
        , case when g.order_match_status = 'NO_STOREFRONT_ORDER' then 1 else 0 end
        , case when g.order_match_status = 'PENDING' then 1 else 0 end
    from ga4_transaction g
    left join web_order w
        on w.bigcommerce_order_key = g.bigcommerce_order_key
    where w.bigcommerce_order_key is null

),

daily as (

    select
          r.store_code
        , r.order_date
        , r.order_source
        , count_if(r.is_web_checkout_sale_order)                                as web_checkout_sale_orders
        , count_if(r.is_web_checkout_sale_order and r.is_linked)                as ga4_linked_sale_orders
        , sum(case when r.is_web_checkout_sale_order then r.net_merchandise_amount_usd end) as web_checkout_net_merchandise_usd
        , sum(case when r.is_web_checkout_sale_order and r.is_linked then r.net_merchandise_amount_usd end) as ga4_linked_net_merchandise_usd
        , sum(r.transactions)                                                   as ga4_purchase_transactions
        , count_if(r.is_linked and r.is_not_sale)                               as ga4_linked_orders_not_sale
        , sum(r.unmatched)                                                      as ga4_transactions_unmatched
        , sum(r.pending)                                                        as ga4_transactions_pending
    from order_row r
    group by r.store_code, r.order_date, r.order_source

)

select
      d.store_code
    , d.order_date
    , dd.date_key                                                               as order_date_key
    , d.order_source

    -- Property
    , p.digital_property_key
    , p.property_code                                                           as platform_account
    , p.business_line
    , p.sales_channel_key

    -- Date
    , dd.fiscal_year
    , dd.fiscal_quarter
    , dd.fiscal_month
    , dd.fiscal_year_week
    , dd.fiscal_year_month_int

    -- a rate reads rated days only: orders run ahead of GA4
    , coalesce(d.order_date <= p.data_through_date, false)                      as is_rated_flag

    -- Capture, by count and by value
    , d.web_checkout_sale_orders
    , d.ga4_linked_sale_orders
    , {{ amount('coalesce(d.web_checkout_net_merchandise_usd, 0)') }}           as web_checkout_net_merchandise_usd
    , {{ amount('coalesce(d.ga4_linked_net_merchandise_usd, 0)') }}             as ga4_linked_net_merchandise_usd

    -- The GA4 side
    , d.ga4_purchase_transactions
    , d.ga4_linked_orders_not_sale
    , d.ga4_transactions_unmatched
    , d.ga4_transactions_pending

    , p.data_through_date
from daily d
inner join property p
    on p.store_code = d.store_code
    and d.order_date >= p.reporting_start_date
left join {{ ref('dim_date') }} dd
    on dd.date = d.order_date
