{{ config(severity = 'warn') }}

-- Over 0.5 percent of a day's GA4 purchases have no storefront order, from the property's reporting start. PENDING
-- purchases are not counted as unmatched.

select
      o.platform_account
    , o.purchase_date
    , count(*)                                  as transactions
    , count_if(o.order_match_status = 'NO_STOREFRONT_ORDER') as unmatched
from {{ ref('fact_digital_order') }} o
inner join {{ ref('dim_digital_property') }} p
    on p.digital_property_key = o.digital_property_key
where o.purchase_date >= p.reporting_start_date
group by o.platform_account, o.purchase_date
having count_if(o.order_match_status = 'NO_STOREFRONT_ORDER') > 0.005 * count(*)
