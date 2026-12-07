{{ config(materialized = 'table') }}

-- REF_CAMPAIGN_REGISTER (EDW-112; DIM_CAMPAIGN spec v1.2, Sections 3.1 and 7.1).
-- One row per governed campaign version, read straight from the campaign_register seed and cast here
-- (no silver stage): the register is a BI-maintained list with no source-system input, the same way
-- ref_stocking_policy reads its seed. campaign_key = xxhash64(campaign_id), stable across versions, so the
-- bridge can resolve to it before the governed dim_campaign exists (PR 2).
-- Effective windows are [effective_from_date, effective_to_date); the seed's 9999-12-31 marks the open row.

with seed_typed as (

    select

          upper(trim(s.campaign_id))                                    as campaign_id
        , trim(s.campaign_name)                                         as campaign_name
        , upper(trim(s.campaign_type))                                  as campaign_type
        , upper(trim(s.initiative_code))                                as initiative_code
        , cast(nullif(trim(s.fiscal_year), '') as int)                  as fiscal_year
        , upper(trim(s.business_line))                                  as business_line
        , nullif(trim(s.primary_brand), '')                             as primary_brand
        , coalesce(nullif(trim(s.objective), ''), 'NOT_SET')            as objective
        , coalesce(nullif(trim(s.audience), ''), 'NOT_SET')             as audience
        , cast(trim(s.is_marketing) as boolean)                         as is_marketing
        , cast(trim(s.is_always_on) as boolean)                         as is_always_on
        , cast(nullif(trim(s.start_date), '') as date)                  as start_date
        , cast(nullif(trim(s.end_date), '') as date)                    as end_date
        , nullif(upper(trim(s.campaign_status_override)), '')           as campaign_status_override
        , trim(s.owner_role)                                            as owner_role
        , nullif(trim(s.cost_center), '')                               as cost_center
        , nullif(trim(s.register_notes), '')                            as register_notes
        , cast(trim(s.effective_from_date) as date)                     as effective_from_date
        , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
        , trim(s.approved_by_role)                                      as approved_by_role
        , cast(nullif(trim(s.approved_date), '') as date)               as approved_date

    from {{ ref('campaign_register') }} s

),

final as (

    select

          {{ generate_surrogate_key(['t.campaign_id']) }}               as campaign_key
        , t.*
        , case when t.effective_to_date = date'9999-12-31' then 1 else 0 end as is_open_row
        , 'campaign_register'                                           as record_source
        , {{ audit_columns() }}

    from seed_typed t

)

select * from final