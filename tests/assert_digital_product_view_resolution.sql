{{ config(severity = 'warn') }}

-- Over 1 percent of a property's GA4 product views in a week name no storefront product, from its reporting start.

select
      e.platform_account
    , date_trunc('week', e.event_date)          as week_start
    , count(*)                                  as product_views
    , count_if(e.bigcommerce_product_key = {{ unknown_member_key() }}) as unresolved
from {{ ref('fact_digital_event') }} e
inner join {{ ref('dim_digital_property') }} p
    on p.digital_property_key = e.digital_property_key
where e.source_system = 'GA4'
  and e.digital_event_type_code = 'PRODUCT_VIEW'
  and e.event_date >= p.reporting_start_date
group by e.platform_account, date_trunc('week', e.event_date)
having count_if(e.bigcommerce_product_key = {{ unknown_member_key() }}) > 0.01 * count(*)
