{{ config(severity = 'warn') }}

-- Two GA4 rows on a consent-mode property that agree on every key part but the pseudo id: one hit sent before and after
-- consent.

select
      e.property_code
    , e.event_timestamp
    , e.event_name
    , e.batch_page_id
    , e.batch_ordering_id
    , e.batch_event_index
    , count(*)                                  as event_rows
from {{ ref('silver_ga4_events') }} e
inner join {{ ref('dim_digital_property') }} p
    on p.property_code = e.property_code
    and p.is_consent_mode_flag
group by all
having count(*) > 1
