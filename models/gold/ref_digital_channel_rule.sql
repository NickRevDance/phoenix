{{ config(materialized = 'table') }}

-- Marketing channel rules over a session's source, medium and GA4 channel group, open rows only. First match by
-- rule_priority wins; a NULL match column means any.

select

      cast(trim(s.rule_priority) as int)                            as rule_priority
    , upper(trim(s.match_type))                                     as match_type
    , nullif(lower(trim(s.match_source)), '')                       as match_source
    , nullif(lower(trim(s.match_medium)), '')                       as match_medium
    , nullif(lower(trim(s.match_ga4_channel_group)), '')            as match_ga4_channel_group
    , upper(trim(s.marketing_channel_code))                         as marketing_channel_code
    , cast(trim(s.effective_from_date) as date)                     as effective_from_date
    , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
    , trim(s.approved_by_role)                                      as approved_by_role
    , cast(nullif(trim(s.approved_date), '') as date)               as approved_date
    , nullif(trim(s.rule_notes), '')                                as rule_notes
    , 'digital_channel_rule'                                        as record_source_table
    , {{ audit_columns() }}

from {{ ref('digital_channel_rule') }} s
where coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') = '9999-12-31'
