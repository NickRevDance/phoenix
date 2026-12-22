{{ config(severity = 'warn') }}

-- GA4 linked fewer of a store's web checkout sale orders over its last 7 rated days than the property's warn threshold.
-- Capture by value is reported beside it.

with

rated_day as (

    select
          c.digital_property_key
        , c.store_code
        , c.order_date
        , sum(c.web_checkout_sale_orders)       as orders
        , sum(c.ga4_linked_sale_orders)         as linked_orders
        , sum(c.web_checkout_net_merchandise_usd) as net_merchandise_usd
        , sum(c.ga4_linked_net_merchandise_usd) as linked_net_merchandise_usd
    from {{ ref('v_metrics_digital_order_capture_daily') }} c
    where c.is_rated_flag
    group by c.digital_property_key, c.store_code, c.order_date
    qualify row_number() over (partition by c.store_code order by c.order_date desc) <= 7

)

select
      r.store_code
    , min(r.order_date)                         as first_date
    , max(r.order_date)                         as last_date
    , sum(r.orders)                             as orders
    , sum(r.linked_orders)                      as linked_orders
    , sum(r.linked_orders) / nullif(sum(r.orders), 0) as capture_by_count
    , sum(r.linked_net_merchandise_usd) / nullif(sum(r.net_merchandise_usd), 0) as capture_by_value
    , max(p.capture_warn_threshold)             as warn_threshold
from rated_day r
inner join {{ ref('dim_digital_property') }} p
    on p.digital_property_key = r.digital_property_key
where p.capture_warn_threshold is not null
group by r.store_code
having sum(r.linked_orders) < max(p.capture_warn_threshold) * sum(r.orders)
