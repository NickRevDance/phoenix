{{ config(materialized = 'table') }}

-- REF_MARKETING_MESSAGE_OVERRIDE (EDW-112; DIM_CAMPAIGN spec v1.2, Section 7.7).
-- Sends or flow messages left out of reporting by hand. message_id is the Klaviyo campaign id on SEND rows and
-- the flow message id on FLOW_MESSAGE rows, so dim_marketing_message joins on one column.

with seed_typed as (

    select

          upper(trim(s.platform_account))                               as platform_account
        , upper(trim(s.message_type))                                   as message_type
        , nullif(trim(s.klaviyo_campaign_id), '')                       as klaviyo_campaign_id
        , nullif(trim(s.flow_message_id), '')                           as flow_message_id
        , cast(trim(s.exclude_from_reporting) as boolean)               as exclude_from_reporting
        , upper(trim(s.exclusion_reason))                               as exclusion_reason
        , nullif(trim(s.override_notes), '')                            as override_notes
        , cast(trim(s.effective_from_date) as date)                     as effective_from_date
        , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
        , trim(s.approved_by_role)                                      as approved_by_role
        , cast(nullif(trim(s.approved_date), '') as date)               as approved_date

    from {{ ref('marketing_message_override') }} s

),

final as (

    select

          t.platform_account
        , t.message_type
        , case when t.message_type = 'SEND' then t.klaviyo_campaign_id else t.flow_message_id end as message_id
        , t.klaviyo_campaign_id
        , t.flow_message_id
        , t.exclude_from_reporting
        , t.exclusion_reason
        , t.override_notes
        , t.effective_from_date
        , t.effective_to_date
        , case when current_date() >= t.effective_from_date and current_date() < t.effective_to_date
            then 1 else 0 end                                           as is_active_row
        , t.approved_by_role
        , t.approved_date
        , 'marketing_message_override'                                  as record_source
        , {{ audit_columns() }}

    from seed_typed t

)

select * from final