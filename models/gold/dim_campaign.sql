with

campaign as (

    select c.*
    from {{ ref('silver_klaviyo_campaign') }} c

),

message as (

    select
          cm.campaign_id
        , count(*)                                                              as message_count
        , array_join(array_sort(collect_set(lower(cm.channel))), ', ')          as send_channel
        , min_by(cm.content_subject, cm.created)                                as subject_line
        , min_by(cm.content_preview_text, cm.created)                           as preview_text
        , min_by(cm.content_from_email, cm.created)                             as from_email
        , min_by(cm.content_from_label, cm.created)                             as from_label
        , min(st.datetime)                                                      as message_send_datetime
    from {{ ref('silver_klaviyo_campaign_message') }} cm
    left join {{ ref('silver_klaviyo_campaign_message_send_time') }} st
        on st.campaign_message_id = cm.id
    group by cm.campaign_id

),

audience as (

    select
          cl.campaign_id
        , cl.list_included_or_excluded
        , cl.list_id
        , coalesce(l.list_name, s.name)                                         as audience_name
    from {{ ref('silver_klaviyo_campaign_list') }} cl
    left join {{ ref('silver_klaviyo_list') }} l
        on l.id = cl.list_id
    left join {{ ref('silver_klaviyo_segment') }} s
        on s.id = cl.list_id

),

audience_rollup as (

    select
          a.campaign_id
        , array_sort(collect_set(case when a.list_included_or_excluded = 'included'
            then named_struct('audience_id', a.list_id, 'audience_name', a.audience_name) end))                   as included_audiences
        , array_sort(collect_set(case when a.list_included_or_excluded = 'excluded'
            then named_struct('audience_id', a.list_id, 'audience_name', a.audience_name) end))                   as excluded_audiences
    from audience a
    group by a.campaign_id

),

tags as (

    select
          ct.campaign_id
        , array_sort(collect_set(t.name))                                       as tag_names
    from {{ ref('silver_klaviyo_campaign_tag') }} ct
    inner join {{ ref('silver_klaviyo_tags') }} t
        on t.id = ct.tag_id
    group by ct.campaign_id

),

final as (

    select
          xxhash64(c.id)                                                        as campaign_key
        , 'Klaviyo'                                                             as source_system
        , c.id                                                                  as campaign_id
        , c.name                                                                as campaign_name
        , c.status                                                              as campaign_status
        , coalesce(c.archived, false)                                           as is_archived
        , msg.send_channel
        , coalesce(msg.message_count, 0)                                        as message_count
        , coalesce(msg.message_count, 0) > 1                                    as is_ab_test
        , msg.subject_line
        , msg.preview_text
        , msg.from_email
        , msg.from_label
        , coalesce(c.send_time, msg.message_send_datetime)                      as send_datetime_utc
        , c.scheduled                                                           as scheduled_datetime_utc
        , c.send_strategy_method
        , c.send_option_use_smart_sending                                       as is_smart_sending
        , c.tracking_options_is_add_utm                                         as is_utm_tracking_added
        -- ids and names come from one id-sorted array so position n is the same audience in both; a deleted
        -- audience with no name keeps its slot as NULL
        , coalesce(transform(ar.included_audiences, x -> x.audience_id), cast(array() as array<string>))   as included_audience_ids
        , coalesce(transform(ar.included_audiences, x -> x.audience_name), cast(array() as array<string>)) as included_audience_names
        , coalesce(ar.included_audiences, cast(array() as array<struct<audience_id: string, audience_name: string>>)) as included_audiences
        , coalesce(transform(ar.excluded_audiences, x -> x.audience_id), cast(array() as array<string>))   as excluded_audience_ids
        , coalesce(transform(ar.excluded_audiences, x -> x.audience_name), cast(array() as array<string>)) as excluded_audience_names
        , coalesce(ar.excluded_audiences, cast(array() as array<struct<audience_id: string, audience_name: string>>)) as excluded_audiences
        , coalesce(tg.tag_names, cast(array() as array<string>))                                       as tag_names
        , c.created                                                             as campaign_created_datetime_utc
        , c.updated                                                             as campaign_updated_datetime_utc
        , {{ audit_columns() }}
    from campaign c
    left join message msg
        on msg.campaign_id = c.id
    left join audience_rollup ar
        on ar.campaign_id = c.id
    left join tags tg
        on tg.campaign_id = c.id

),

unknown_member as (

    select
          cast({{ unknown_member_key() }} as bigint) as campaign_key
        , 'Klaviyo' as source_system
        , 'UNKNOWN' as campaign_id
        , 'Unknown' as campaign_name
        , cast(null as string) as campaign_status
        , cast(null as boolean) as is_archived
        , cast(null as string) as send_channel
        , cast(null as bigint) as message_count
        , cast(null as boolean) as is_ab_test
        , cast(null as string) as subject_line
        , cast(null as string) as preview_text
        , cast(null as string) as from_email
        , cast(null as string) as from_label
        , cast(null as timestamp) as send_datetime_utc
        , cast(null as timestamp) as scheduled_datetime_utc
        , cast(null as string) as send_strategy_method
        , cast(null as boolean) as is_smart_sending
        , cast(null as boolean) as is_utm_tracking_added
        , cast(null as array<string>) as included_audience_ids
        , cast(null as array<string>) as included_audience_names
        , cast(null as array<struct<audience_id: string, audience_name: string>>) as included_audiences
        , cast(null as array<string>) as excluded_audience_ids
        , cast(null as array<string>) as excluded_audience_names
        , cast(null as array<struct<audience_id: string, audience_name: string>>) as excluded_audiences
        , cast(null as array<string>) as tag_names
        , cast(null as timestamp) as campaign_created_datetime_utc
        , cast(null as timestamp) as campaign_updated_datetime_utc
        , current_timestamp() as etl_insert_datetime
        , current_timestamp() as etl_update_datetime

)

select * from final
union all
select * from unknown_member
