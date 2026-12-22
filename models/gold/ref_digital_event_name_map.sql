{{ config(materialized = 'table') }}

-- Event type of each GA4 event name and Klaviyo onsite metric, open rows only. EXCLUDE names never reach gold.

select

      trim(s.source_system)                                         as source_system
    , upper(trim(s.match_type))                                     as match_type
    , trim(s.source_event_name)                                     as source_event_name
    , nullif(trim(s.integration_name), '')                          as integration_name
    , nullif(upper(trim(s.digital_event_type_code)), '')            as digital_event_type_code
    , upper(trim(s.load_rule))                                      as load_rule
    , cast(trim(s.effective_from_date) as date)                     as effective_from_date
    , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
    , trim(s.approved_by_role)                                      as approved_by_role
    , cast(nullif(trim(s.approved_date), '') as date)               as approved_date
    , nullif(trim(s.event_map_notes), '')                           as event_map_notes
    , 'digital_event_name_map'                                      as record_source_table
    , {{ audit_columns() }}

from {{ ref('digital_event_name_map') }} s
where coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') = '9999-12-31'
