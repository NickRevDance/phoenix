{{ config(materialized = 'table') }}

-- Role of each host per GA4 property, open rows only. host_pattern is a LIKE pattern; a NULL property_code means every
-- property.

select

      nullif(upper(trim(s.property_code)), '')                      as property_code
    , lower(trim(s.host_pattern))                                   as host_pattern
    , upper(trim(s.host_role))                                      as host_role
    , cast(trim(s.effective_from_date) as date)                     as effective_from_date
    , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
    , trim(s.approved_by_role)                                      as approved_by_role
    , cast(nullif(trim(s.approved_date), '') as date)               as approved_date
    , nullif(trim(s.host_notes), '')                                as host_notes
    , 'digital_property_host'                                       as record_source_table
    , {{ audit_columns() }}

from {{ ref('digital_property_host') }} s
where coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') = '9999-12-31'
