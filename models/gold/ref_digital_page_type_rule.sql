{{ config(materialized = 'table') }}

-- Page type rules, open rows only. First match by rule_priority wins; no match reads CONTENT. match_value holds a host
-- role on HOST_ROLE rows, a path on EXACT and PREFIX rows, and is NULL on the listing rows.

select

      cast(trim(s.rule_priority) as int)                            as rule_priority
    , upper(trim(s.match_type))                                     as match_type
    , nullif(trim(s.match_value), '')                               as match_value
    , upper(trim(s.page_type))                                      as page_type
    , nullif(upper(trim(s.property_code)), '')                      as property_code
    , cast(trim(s.effective_from_date) as date)                     as effective_from_date
    , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
    , trim(s.approved_by_role)                                      as approved_by_role
    , cast(nullif(trim(s.approved_date), '') as date)               as approved_date
    , nullif(trim(s.rule_notes), '')                                as rule_notes
    , 'digital_page_type_rule'                                      as record_source_table
    , {{ audit_columns() }}

from {{ ref('digital_page_type_rule') }} s
where coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') = '9999-12-31'
