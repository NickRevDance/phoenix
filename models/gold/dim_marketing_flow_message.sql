with

flow_message as (

    select fm.*
    from {{ ref('silver_klaviyo_flow_message') }} fm

),

flow_action as (

    select fa.*
    from {{ ref('silver_klaviyo_flow_action') }} fa

),

flow as (

    select f.*
    from {{ ref('silver_klaviyo_flow') }} f

),

utm as (

    select
          u.flow_action_id
        , max(case when u.name = 'utm_source' then u.value end)                 as utm_source
        , max(case when u.name = 'utm_medium' then u.value end)                 as utm_medium
        , max(case when u.name = 'utm_campaign' then u.value end)               as utm_campaign
        , max(case when u.name = 'utm_content' then u.value end)                as utm_content
        , max(case when u.name = 'utm_term' then u.value end)                   as utm_term
    from {{ ref('silver_klaviyo_flow_action_tracking_utm_param') }} u
    group by u.flow_action_id

),

final as (

    select
          xxhash64(fm.id)                                                       as marketing_flow_message_key
        , 'Klaviyo'                                                             as source_system
        , fm.id                                                                 as flow_message_id
        , fm.name                                                               as flow_message_name
        , lower(fm.channel)                                                     as send_channel
        , case when fa.flow_id is not null then xxhash64(fa.flow_id) end        as marketing_flow_key
        , fa.flow_id
        , f.name                                                                as flow_name
        , f.status                                                              as flow_status
        , f.trigger_type                                                        as flow_trigger_type
        , fm.flow_action_id
        , fa.action_type                                                        as flow_action_type
        , fa.status                                                             as flow_action_status
        , fa.send_options_is_transactional                                      as is_transactional
        , fa.send_options_use_smart_sending                                     as is_smart_sending
        , fm.content_subject                                                    as subject_line
        , fm.content_preview_text                                               as preview_text
        , fm.content_from_email                                                 as from_email
        , fm.content_from_label                                                 as from_label
        , u.utm_source
        , u.utm_medium
        , u.utm_campaign
        , u.utm_content
        , u.utm_term
        , fm.created                                                            as flow_message_created_datetime_utc
        , fm.updated                                                            as flow_message_updated_datetime_utc
        , {{ audit_columns() }}
    from flow_message fm
    left join flow_action fa
        on fa.id = fm.flow_action_id
    left join flow f
        on f.id = fa.flow_id
    left join utm u
        on u.flow_action_id = fm.flow_action_id

),

unknown_member as (

    select
          cast({{ unknown_member_key() }} as bigint) as marketing_flow_message_key
        , 'Klaviyo' as source_system
        , 'UNKNOWN' as flow_message_id
        , 'Unknown' as flow_message_name
        , cast(null as string) as send_channel
        , cast({{ unknown_member_key() }} as bigint) as marketing_flow_key
        , cast(null as string) as flow_id
        , cast(null as string) as flow_name
        , cast(null as string) as flow_status
        , cast(null as string) as flow_trigger_type
        , cast(null as string) as flow_action_id
        , cast(null as string) as flow_action_type
        , cast(null as string) as flow_action_status
        , cast(null as boolean) as is_transactional
        , cast(null as boolean) as is_smart_sending
        , cast(null as string) as subject_line
        , cast(null as string) as preview_text
        , cast(null as string) as from_email
        , cast(null as string) as from_label
        , cast(null as string) as utm_source
        , cast(null as string) as utm_medium
        , cast(null as string) as utm_campaign
        , cast(null as string) as utm_content
        , cast(null as string) as utm_term
        , cast(null as timestamp) as flow_message_created_datetime_utc
        , cast(null as timestamp) as flow_message_updated_datetime_utc
        , current_timestamp() as etl_insert_datetime
        , current_timestamp() as etl_update_datetime

)

select * from final
union all
select * from unknown_member
