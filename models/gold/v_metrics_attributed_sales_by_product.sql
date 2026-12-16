{{ config(materialized = 'view') }}

-- V_METRICS_ATTRIBUTED_SALES_BY_PRODUCT (EDW-113). Invoiced sales by product on orders with a headline claim, one claim
-- per order, so an order's lines appear once. Dated by order date. invoiced_qty and invoiced_net_sales_usd are the
-- order's own invoice lines; linked_return_value_usd is the credit on return orders that point back to it. Never add it
-- to total invoiced sales.

with

headline as (

    select
          a.d365_sales_order_id
        , a.campaign_key
        , a.platform_account
        , a.marketing_channel_key
        , a.attribution_model
        , a.confidence_tier
        , a.order_date_key
        , a.order_date
    from {{ ref('fact_marketing_attribution') }} a
    where a.is_headline_claim
      and a.order_match_status = 'MATCHED'

),

invoice_line as (

    select
          i.order_id
        , i.product_key
        , i.invoiced_qty
        , i.net_sales_amount_usd
    from {{ ref('fact_sales_invoice') }} i
    where i.order_id is not null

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

order_line as (

    select
          i.order_id
        , i.product_key
        , i.invoiced_qty
        , i.net_sales_amount_usd                                                as invoiced_net_sales_usd
        , cast(null as decimal(38,6))                                           as linked_return_value_usd
    from invoice_line i

    union all

    select
          r.original_order_id
        , i.product_key
        , cast(null as decimal(38,6))
        , cast(null as decimal(38,6))
        , i.net_sales_amount_usd
    from return_order r
    inner join invoice_line i
        on i.order_id = r.return_order_id

),

daily as (

    select
          h.campaign_key
        , h.platform_account
        , h.marketing_channel_key
        , h.attribution_model
        , h.confidence_tier
        , l.product_key
        , h.order_date_key
        , h.order_date
        , sum(l.invoiced_qty)                                                   as invoiced_qty
        , sum(l.invoiced_net_sales_usd)                                         as invoiced_net_sales_usd
        , sum(l.linked_return_value_usd)                                        as linked_return_value_usd
    from headline h
    inner join order_line l
        on l.order_id = h.d365_sales_order_id
    group by h.campaign_key, h.platform_account, h.marketing_channel_key, h.attribution_model, h.confidence_tier
           , l.product_key, h.order_date_key, h.order_date

),

built as (

    select max(a.etl_update_datetime)                                           as built_at
    from {{ ref('fact_marketing_attribution') }} a

),

freshness as (

    select max(e.source_synced_datetime)                                        as data_through_datetime
    from {{ ref('fact_marketing_event') }} e
    cross join built b
    where e.source_synced_datetime <= b.built_at

)

select
      d.campaign_key
    , d.platform_account
    , d.marketing_channel_key
    , d.attribution_model
    , d.confidence_tier
    , d.product_key
    , d.order_date_key
    , d.order_date
    , c.campaign_id
    , c.campaign_name
    , ch.marketing_channel_code
    , ch.marketing_channel_name
    , p.product_id
    , p.style_number
    , p.style_name
    , p.summary_class
    , p.product_group
    , p.reporting_category_group
    , p.reporting_subcategory
    , {{ amount('coalesce(d.invoiced_qty, 0)') }}                               as invoiced_qty
    , {{ amount('coalesce(d.invoiced_net_sales_usd, 0)') }}                     as invoiced_net_sales_usd
    , {{ amount('coalesce(d.linked_return_value_usd, 0)') }}                    as linked_return_value_usd
    , f.data_through_datetime
from daily d
cross join freshness f
left join {{ ref('v_dim_campaign_current') }} c
    on c.campaign_key = d.campaign_key
left join {{ ref('dim_marketing_channel') }} ch
    on ch.marketing_channel_key = d.marketing_channel_key
left join {{ ref('v_dim_product_current') }} p
    on p.product_key = d.product_key
