{{ config(severity = 'warn') }}

-- web_checkout_sale_orders on the capture view equals a direct count on fact_web_order, by store and day.

with

direct as (

    select
          o.store_code
        , o.order_date
        , count(*)                              as orders
    from {{ ref('fact_web_order') }} o
    inner join {{ ref('dim_digital_property') }} p
        on p.store_code = o.store_code
        and p.is_ecommerce_instrumented_flag
        and o.order_date >= p.reporting_start_date
    where o.is_sale_order
      and lower(trim(o.order_source)) in ('www', 'iphone', 'android', 'ipad')
    group by o.store_code, o.order_date

),

capture as (

    select
          c.store_code
        , c.order_date
        , sum(c.web_checkout_sale_orders)       as orders
    from {{ ref('v_metrics_digital_order_capture_daily') }} c
    group by c.store_code, c.order_date

)

select
      coalesce(d.store_code, c.store_code)      as store_code
    , coalesce(d.order_date, c.order_date)      as order_date
    , d.orders                                  as direct_orders
    , c.orders                                  as capture_orders
from direct d
full outer join capture c
    on c.store_code = d.store_code
    and c.order_date = d.order_date
where coalesce(d.orders, 0) <> coalesce(c.orders, 0)
