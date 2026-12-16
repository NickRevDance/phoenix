{{ config(materialized = 'table') }}

-- Category, owner, channel and message event type of each Klaviyo metric (EDW-113). integration_name is NULL
-- where the category holds for the metric name under any integration.

with seed_typed as (

    select

          upper(trim(s.platform))                                       as platform
        , trim(s.metric_name)                                           as metric_name
        , nullif(trim(s.integration_name), '')                          as integration_name
        , upper(trim(s.event_category))                                 as event_category
        , upper(trim(s.owner_spec))                                     as owner_spec
        , nullif(upper(trim(s.marketing_channel_code)), '')             as marketing_channel_code
        , nullif(lower(trim(s.message_event_type)), '')                 as message_event_type
        , cast(trim(s.effective_from_date) as date)                     as effective_from_date
        , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
        , trim(s.approved_by_role)                                      as approved_by_role
        , cast(nullif(trim(s.approved_date), '') as date)               as approved_date
        , nullif(trim(s.category_notes), '')                            as category_notes

    from {{ ref('marketing_event_category') }} s

),

final as (

    select

          t.*
        , case when t.effective_to_date = date'9999-12-31' then 1 else 0 end as is_open_row
        , 'marketing_event_category'                                    as record_source
        , {{ audit_columns() }}

    from seed_typed t

)

select * from final
