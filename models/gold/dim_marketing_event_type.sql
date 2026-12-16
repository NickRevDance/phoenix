with

metric as (

    select m.*
    from {{ ref('silver_klaviyo_metric') }} m

),

conversion_setting as (

    select s.setting_value                                                      as conversion_metric_id
    from {{ ref('ref_attribution_setting') }} s
    where s.platform = 'KLAVIYO'
      and s.platform_account = 'REVOLUTION'
      and s.setting_name = 'CONVERSION_METRIC_ID'
      and s.is_open_row = 1

),

-- a row naming the integration wins over the name-only row
category as (

    select
          m.id                                                                  as metric_id
        , c.event_category
        , c.owner_spec
        , c.marketing_channel_code
        , c.message_event_type
    from metric m
    inner join {{ ref('ref_marketing_event_category') }} c
        on c.platform = 'KLAVIYO'
        and lower(c.metric_name) = lower(trim(m.name))
        and (c.integration_name is null or lower(c.integration_name) = lower(trim(m.integration_name)))
        and c.is_open_row = 1
    qualify row_number() over (partition by m.id order by case when c.integration_name is null then 1 else 0 end) = 1

),

channel as (

    select
          ch.marketing_channel_key
        , ch.marketing_channel_code
    from {{ ref('dim_marketing_channel') }} ch

),

final as (

    select
          xxhash64(m.id)                                                        as marketing_event_type_key
        , 'Klaviyo'                                                             as source_system
        , m.id                                                                  as metric_id
        , m.name                                                                as metric_name
        , m.integration_name
        , m.integration_category
        , coalesce(c.event_category, 'UNCLASSIFIED')                            as event_category
        , c.owner_spec
        , coalesce(ch.marketing_channel_key, cast({{ unknown_member_key() }} as bigint)) as marketing_channel_key
        , c.message_event_type
        , case when c.marketing_channel_code in ('EMAIL', 'SMS', 'PUSH') then lower(c.marketing_channel_code) end as message_channel
        , coalesce(m.id = cs.conversion_metric_id, false)                       as is_conversion_metric
        , m.created                                                             as metric_created_datetime_utc
        , m.updated                                                             as metric_updated_datetime_utc
        , {{ audit_columns() }}
    from metric m
    left join category c
        on c.metric_id = m.id
    left join channel ch
        on ch.marketing_channel_code = c.marketing_channel_code
    left join conversion_setting cs
        on cs.conversion_metric_id = m.id

),

unknown_member as (

    select
          cast({{ unknown_member_key() }} as bigint) as marketing_event_type_key
        , 'Klaviyo' as source_system
        , 'UNKNOWN' as metric_id
        , 'Unknown' as metric_name
        , cast(null as string) as integration_name
        , cast(null as string) as integration_category
        , 'UNKNOWN' as event_category
        , cast(null as string) as owner_spec
        , cast({{ unknown_member_key() }} as bigint) as marketing_channel_key
        , cast(null as string) as message_event_type
        , cast(null as string) as message_channel
        , cast(null as boolean) as is_conversion_metric
        , cast(null as timestamp) as metric_created_datetime_utc
        , cast(null as timestamp) as metric_updated_datetime_utc
        , current_timestamp() as etl_insert_datetime
        , current_timestamp() as etl_update_datetime

)

select * from final
union all
select * from unknown_member
