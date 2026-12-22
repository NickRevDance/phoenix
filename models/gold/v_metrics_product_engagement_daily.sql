{{ config(materialized = 'view') }}

-- V_METRICS_PRODUCT_ENGAGEMENT_DAILY (EDW-114). Product interest by day, source, account, property and storefront
-- product. GA4 and Klaviyo see the same shoppers, so the two sources are never summed. The *_unique_daily counts do not
-- add over days or products. Events with no resolved product sit on -1. GA4 rows start at the property's reporting
-- start; Klaviyo rows carry their full history.

with

freshness as (

    select
          e.source_system
        , e.platform_account
        , max(e.event_date)                                                     as data_through_date
    from {{ ref('fact_digital_event') }} e
    group by e.source_system, e.platform_account

),

-- the listing is at variant grain; name, SKU and brand are the parent product's
product as (

    select
          xxhash64(l.store_code, l.bigcommerce_product_id)                      as bigcommerce_product_key
        , min(l.product_name)                                                   as product_name
        , min(l.product_sku)                                                    as product_sku
        , min(l.brand_name)                                                     as brand_name
    from {{ ref('dim_product_listing') }} l
    where l.bigcommerce_product_id is not null
    group by l.store_code, l.bigcommerce_product_id

),

daily as (

    select
          e.event_date
        , e.event_date_key
        , e.source_system
        , e.platform_account
        , e.business_line
        , e.digital_property_key
        , e.bigcommerce_product_key
        , count_if(e.digital_event_type_code = 'PRODUCT_VIEW')                  as product_views
        , count_if(e.digital_event_type_code = 'ADD_TO_CART')                   as add_to_carts
        , count_if(e.digital_event_type_code = 'REMOVE_FROM_CART')              as remove_from_carts
        , count(distinct case
            when e.digital_event_type_code <> 'PRODUCT_VIEW' then null
            when e.source_system = 'GA4' then nullif(e.digital_visitor_key, {{ unknown_member_key() }})
            else nullif(e.marketing_profile_key, {{ unknown_member_key() }})
          end)                                                                  as viewers_unique_daily
        , count(distinct case
            when e.digital_event_type_code = 'PRODUCT_VIEW' and e.source_system = 'Klaviyo'
            then nullif(e.customer_key, {{ unknown_member_key() }})
          end)                                                                  as known_customers_unique_daily
    from {{ ref('fact_digital_event') }} e
    left join {{ ref('dim_digital_property') }} p
        on p.digital_property_key = e.digital_property_key
    where e.digital_event_type_code in ('PRODUCT_VIEW', 'ADD_TO_CART', 'REMOVE_FROM_CART')
      and (e.source_system = 'Klaviyo' or e.event_date >= p.reporting_start_date)
    group by all

)

select
      d.event_date
    , d.event_date_key
    , d.source_system
    , d.platform_account
    , d.digital_property_key
    , d.bigcommerce_product_key

    -- Property
    , d.business_line
    , p.store_code
    , coalesce(p.sales_channel_key, {{ unknown_member_key() }})                 as sales_channel_key

    -- Product, as listed today. NULL when the product has left the catalogue
    , case when d.bigcommerce_product_key = {{ unknown_member_key() }} then 'Unknown' else pr.product_name end as product_name
    , pr.product_sku
    , pr.brand_name
    -- waits on v_dim_storefront_product (EDW-221)
    , cast(null as string)                                                      as style_number

    -- Date
    , dd.fiscal_year
    , dd.fiscal_quarter
    , dd.fiscal_month
    , dd.fiscal_year_week
    , dd.fiscal_year_month_int

    , d.product_views
    , d.add_to_carts
    , d.remove_from_carts
    , d.viewers_unique_daily
    , case when d.source_system = 'Klaviyo' then d.known_customers_unique_daily end as known_customers_unique_daily

    , f.data_through_date
from daily d
left join freshness f
    on f.source_system = d.source_system
    and f.platform_account = d.platform_account
left join {{ ref('dim_digital_property') }} p
    on p.digital_property_key = d.digital_property_key
left join product pr
    on pr.bigcommerce_product_key = d.bigcommerce_product_key
left join {{ ref('dim_date') }} dd
    on dd.date_key = d.event_date_key
