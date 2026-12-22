{{ config(severity = 'warn') }}

-- Session order values equal the order link's, over linked web checkout sale orders that have a session.

with

session_value as (

    select
          s.platform_account
        , sum(s.linked_sale_order_count)                as orders
        , sum(s.ga4_linked_net_merchandise_usd)         as net_merchandise_usd
        , sum(s.ga4_linked_invoiced_net_sales_usd)      as invoiced_net_sales_usd
        , sum(s.ga4_linked_return_value_usd)            as linked_return_value_usd
    from {{ ref('fact_digital_session') }} s
    group by s.platform_account

),

order_value as (

    select
          o.platform_account
        , count(*)                                      as orders
        , sum(o.net_merchandise_amount_usd)             as net_merchandise_usd
        , sum(o.invoiced_net_sales_usd)                 as invoiced_net_sales_usd
        , sum(o.linked_return_value_usd)                as linked_return_value_usd
    from {{ ref('fact_digital_order') }} o
    where o.is_sale_order_flag
      and o.is_web_checkout_flag
      and o.digital_session_key <> {{ unknown_member_key() }}
    group by o.platform_account

)

select
      coalesce(s.platform_account, o.platform_account)  as platform_account
    , s.orders                                          as session_orders
    , o.orders                                          as link_orders
    , s.net_merchandise_usd                             as session_net_merchandise_usd
    , o.net_merchandise_usd                             as link_net_merchandise_usd
from session_value s
full outer join order_value o
    on o.platform_account = s.platform_account
where coalesce(s.orders, 0) <> coalesce(o.orders, 0)
   or coalesce(s.net_merchandise_usd, 0) <> coalesce(o.net_merchandise_usd, 0)
   or coalesce(s.invoiced_net_sales_usd, 0) <> coalesce(o.invoiced_net_sales_usd, 0)
   or coalesce(s.linked_return_value_usd, 0) <> coalesce(o.linked_return_value_usd, 0)
