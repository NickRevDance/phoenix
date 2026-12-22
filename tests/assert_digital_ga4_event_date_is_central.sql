{{ config(severity = 'warn') }}

-- GA4's own event date differs from the computed Central date: a property's time zone setting has changed.

select
      e.property_code
    , e.event_date                              as ga4_event_date
    , count(*)                                  as events
from {{ ref('silver_ga4_events') }} e
where e.event_date <> to_date(from_utc_timestamp(e.event_datetime_utc, 'America/Chicago'))
group by e.property_code, e.event_date
