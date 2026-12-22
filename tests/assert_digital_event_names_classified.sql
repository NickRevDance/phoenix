{{ config(severity = 'warn') }}

-- Event names that read UNCLASSIFIED: each needs a ref_digital_event_name_map row.

select
      e.source_system
    , e.platform_account
    , e.source_event_name
    , count(*)                                  as events
    , min(e.event_date)                         as first_date
    , max(e.event_date)                         as last_date
from {{ ref('fact_digital_event') }} e
where e.digital_event_type_code = 'UNCLASSIFIED'
group by e.source_system, e.platform_account, e.source_event_name
