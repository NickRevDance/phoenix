{{ config(severity = 'warn') }}

-- Every Klaviyo metric the category seed calls ONSITE has an event map row.

select
      c.metric_name
    , c.integration_name
from {{ ref('ref_marketing_event_category') }} c
left join {{ ref('ref_digital_event_name_map') }} m
    on m.source_system = 'Klaviyo'
    and m.source_event_name = c.metric_name
    and (m.integration_name is null or m.integration_name = c.integration_name)
where c.is_open_row = 1
  and c.event_category = 'ONSITE'
  and m.source_event_name is null
