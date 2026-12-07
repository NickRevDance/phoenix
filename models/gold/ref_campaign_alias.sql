{{ config(materialized = 'table') }}

-- REF_CAMPAIGN_ALIAS (EDW-112; DIM_CAMPAIGN spec v1.2, Sections 3.4 and 7.2).
-- One row per alias version from the campaign_alias seed. match_value_normalized is what the bridge
-- compares: trimmed and lower-cased, except OBJECT_ID, which stays case-sensitive because older Klaviyo
-- campaign ids and all flow ids are six-character, case-sensitive strings.
-- rule_rank orders the rules (R0 to R6, R2a = 25) and is the only place that order is written down. Within R6, a
-- program tag that maps to TRANSACTIONAL (Transactional, Admin, Nimbly, Models) outranks a lifecycle tag (Stage_*,
-- list maintenance), so a flow tagged Transactional and Stage_Loyalty is transactional, not ambiguous.

with seed_typed as (

    select

          upper(trim(s.match_platform))                                 as match_platform
        , upper(trim(s.match_type))                                     as match_type
        , trim(s.match_value)                                           as match_value
        , upper(trim(s.campaign_id))                                    as campaign_id
        , cast(trim(s.effective_from_date) as date)                     as effective_from_date
        , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
        , trim(s.approved_by_role)                                      as approved_by_role
        , cast(nullif(trim(s.approved_date), '') as date)               as approved_date
        , nullif(trim(s.alias_notes), '')                               as alias_notes

    from {{ ref('campaign_alias') }} s

),

final as (

    select

          t.match_platform
        , t.match_type
        , t.match_value
        , case when t.match_type = 'OBJECT_ID' then t.match_value else lower(t.match_value) end as match_value_normalized
        , case t.match_type
            when 'OBJECT_ID'     then 0
            when 'NAME_EXACT'    then 10
            when 'TAG'           then 20
            when 'NAME_CONTAINS' then 25
            when 'UTM_PREFIX'    then 30
            when 'CODE_EXACT'    then 40
            when 'PARENT_NAME'   then 50
            when 'PROGRAM_TAG'   then case when upper(trim(t.campaign_id)) = 'TRANSACTIONAL' then 60 else 61 end
          end                                                           as rule_rank
        , case t.match_type
            when 'OBJECT_ID'   then 'OVERRIDE'
            when 'PARENT_NAME' then 'PARENT'
            else t.match_type
          end                                                           as link_method
        , t.campaign_id
        , {{ generate_surrogate_key(['t.campaign_id']) }}               as campaign_key
        , t.effective_from_date
        , t.effective_to_date
        , case when current_date() >= t.effective_from_date and current_date() < t.effective_to_date
            then 1 else 0 end                                           as is_active_alias
        , t.approved_by_role
        , t.approved_date
        , t.alias_notes
        , 'campaign_alias'                                              as record_source
        , {{ audit_columns() }}

    from seed_typed t

)

select * from final