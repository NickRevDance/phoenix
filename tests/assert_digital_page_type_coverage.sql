{{ config(severity = 'warn') }}

-- Over 5 percent of a property's GA4 page views in a week read CONTENT or UNKNOWN, from its reporting start: a page
-- type rule or listing has fallen behind the site.

select
      e.platform_account
    , date_trunc('week', e.event_date)          as week_start
    , count(*)                                  as page_views
    , count_if(e.page_type in ('CONTENT', 'UNKNOWN')) as untyped
from {{ ref('fact_digital_event') }} e
inner join {{ ref('dim_digital_property') }} p
    on p.digital_property_key = e.digital_property_key
where e.source_system = 'GA4'
  and e.digital_event_type_code = 'PAGE_VIEW'
  and e.event_date >= p.reporting_start_date
group by e.platform_account, date_trunc('week', e.event_date)
having count_if(e.page_type in ('CONTENT', 'UNKNOWN')) > 0.05 * count(*)
