{{ config(severity = 'warn') }}

-- Over 800,000 events for a property in one day. GA4 stops a standard property's export at 1 million a day.

select
      e.property_code
    , e.event_date
    , count(*)                                  as events
from {{ ref('silver_ga4_events') }} e
group by e.property_code, e.event_date
having count(*) > 800000
