with

flow as (

    select f.*
    from {{ ref('silver_klaviyo_flow') }} f

),

message as (

    select
          fa.flow_id
        , count(*)                                                              as message_count
        , array_join(array_sort(collect_set(lower(fm.channel))), ', ')          as send_channel
    from {{ ref('silver_klaviyo_flow_message') }} fm
    inner join {{ ref('silver_klaviyo_flow_action') }} fa
        on fa.id = fm.flow_action_id
    group by fa.flow_id

),

tags as (

    select
          ft.flow_id
        , array_sort(collect_set(t.name))                                       as tag_names
    from {{ ref('silver_klaviyo_flow_tag') }} ft
    inner join {{ ref('silver_klaviyo_tags') }} t
        on t.id = ft.tag_id
    group by ft.flow_id

),

final as (

    select
          xxhash64(f.id)                                                        as marketing_flow_key
        , 'klaviyo'                                                             as source_system
        , f.id                                                                  as flow_id
        , f.name                                                                as flow_name
        , f.status                                                              as flow_status
        , coalesce(f.archived, false)                                           as is_archived
        , f.trigger_type
        , msg.send_channel
        , coalesce(msg.message_count, 0)                                        as message_count
        , coalesce(tg.tag_names, cast(array() as array<string>))                                       as tag_names
        , f.created                                                             as flow_created_datetime_utc
        , f.updated                                                             as flow_updated_datetime_utc
        , {{ audit_columns() }}
    from flow f
    left join message msg
        on msg.flow_id = f.id
    left join tags tg
        on tg.flow_id = f.id

)

select * from final
