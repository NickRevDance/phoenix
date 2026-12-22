{{ config(severity = 'warn', warn_if = '>1000000000') }}

-- Reported, never a warning: sessions whose linked orders belong to more than one D365 customer. The session carries
-- the first order's.

select
      o.digital_session_key
    , o.platform_account
    , count(*)                                  as linked_orders
    , count(distinct o.customer_key)            as customers
from {{ ref('fact_digital_order') }} o
where o.digital_session_key <> {{ unknown_member_key() }}
  and o.customer_key <> {{ unknown_member_key() }}
group by o.digital_session_key, o.platform_account
having count(distinct o.customer_key) > 1
