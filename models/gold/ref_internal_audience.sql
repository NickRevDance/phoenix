{{ config(materialized = 'table') }}

-- REF_INTERNAL_AUDIENCE (EDW-112; DIM_CAMPAIGN spec v1.2, Section 7.6).
-- Klaviyo lists and segments that hold only internal recipients. Feeds dim_audience.is_internal_audience and
-- dim_marketing_message.is_internal_audience_only. Audience ids stay case-sensitive.

with seed_typed as (

    select

          upper(trim(s.platform_account))                               as platform_account
        , trim(s.audience_id)                                           as audience_id
        , upper(trim(s.internal_reason))                                as internal_reason
        , nullif(trim(s.audience_notes), '')                            as audience_notes
        , cast(trim(s.effective_from_date) as date)                     as effective_from_date
        , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
        , trim(s.approved_by_role)                                      as approved_by_role
        , cast(nullif(trim(s.approved_date), '') as date)               as approved_date

    from {{ ref('internal_audience') }} s

),

final as (

    select

          t.*
        , case when current_date() >= t.effective_from_date and current_date() < t.effective_to_date
            then 1 else 0 end                                           as is_active_row
        , 'internal_audience'                                           as record_source
        , {{ audit_columns() }}

    from seed_typed t

)

select * from final