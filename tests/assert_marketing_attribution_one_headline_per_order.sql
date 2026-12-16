{{ config(severity = 'warn') }}

-- EDW-113: at most one headline claim per D365 order, and none on a message left out of reporting.

select f.d365_sales_order_id, 'more than one headline claim' as failure_reason
from {{ ref('fact_marketing_attribution') }} f
where f.is_headline_claim
group by f.d365_sales_order_id
having count(*) > 1

union all

select f.d365_sales_order_id, 'headline on an excluded message'
from {{ ref('fact_marketing_attribution') }} f
inner join {{ ref('dim_marketing_message') }} m
    on m.marketing_message_key = f.marketing_message_key
where f.is_headline_claim
  and m.exclude_from_reporting
