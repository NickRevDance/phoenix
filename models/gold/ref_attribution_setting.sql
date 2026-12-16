{{ config(materialized = 'table') }}

-- Klaviyo attribution settings per account, effective-dated (EDW-113). Windows are
-- [effective_from_date, effective_to_date) in Central dates; 9999-12-31 marks the open row.

with seed_typed as (

    select

          upper(trim(s.platform))                                       as platform
        , upper(trim(s.platform_account))                               as platform_account
        , upper(trim(s.setting_name))                                   as setting_name
        , upper(trim(s.marketing_channel_code))                         as marketing_channel_code
        , upper(trim(s.interaction_type))                               as interaction_type
        , trim(s.setting_value)                                         as setting_value
        , cast(trim(s.effective_from_date) as date)                     as effective_from_date
        , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
        , trim(s.approved_by_role)                                      as approved_by_role
        , cast(nullif(trim(s.approved_date), '') as date)               as approved_date
        , nullif(trim(s.setting_notes), '')                             as setting_notes

    from {{ ref('attribution_setting') }} s

),

final as (

    select

          t.*
        , case when t.effective_to_date = date'9999-12-31' then 1 else 0 end as is_open_row
        , 'attribution_setting'                                         as record_source
        , {{ audit_columns() }}

    from seed_typed t

)

select * from final
