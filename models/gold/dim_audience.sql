with

audience as (

    select
          'list'                                                                as audience_type
        , l.id                                                                  as audience_id
        , l.list_name                                                           as audience_name
        , cast(null as string)                                                  as segment_definition
        , l.created
        , l.updated
        , coalesce(l._fivetran_deleted, false)                                  as is_source_deleted
    from {{ ref('silver_klaviyo_list') }} l

    union all

    select
          'segment'                                                             as audience_type
        , s.id                                                                  as audience_id
        , s.name                                                                as audience_name
        , s.definition                                                          as segment_definition
        , s.created
        , s.updated
        , coalesce(s._fivetran_deleted, false)                                  as is_source_deleted
    from {{ ref('silver_klaviyo_segment') }} s

),

members as (

    select
          'list'                                                                as audience_type
        , lp.list_id                                                            as audience_id
        , count(*)                                                              as member_count
    from {{ ref('silver_klaviyo_list_person') }} lp
    group by lp.list_id

    union all

    select
          'segment'                                                             as audience_type
        , sp.segment_id                                                         as audience_id
        , count(*)                                                              as member_count
    from {{ ref('silver_klaviyo_segment_person') }} sp
    group by sp.segment_id

),

tags as (

    select
          'list'                                                                as audience_type
        , lt.list_id                                                            as audience_id
        , array_sort(collect_set(t.name))                                       as tag_names
    from {{ ref('silver_klaviyo_list_tag') }} lt
    inner join {{ ref('silver_klaviyo_tags') }} t
        on t.id = lt.tag_id
    group by lt.list_id

    union all

    select
          'segment'                                                             as audience_type
        , st.segment_id                                                         as audience_id
        , array_sort(collect_set(t.name))                                       as tag_names
    from {{ ref('silver_klaviyo_segment_tag') }} st
    inner join {{ ref('silver_klaviyo_tags') }} t
        on t.id = st.tag_id
    group by st.segment_id

),

internal_audience as (

    -- EDW-112 (DIM_CAMPAIGN spec v1.2, Section 7.6): lists and segments holding only internal recipients
    select ia.audience_id
    from {{ ref('ref_internal_audience') }} ia
    where ia.is_active_row = 1
      and ia.platform_account = 'REVOLUTION'

),

final as (

    select
          xxhash64(a.audience_type, a.audience_id)                              as audience_key
        , 'Klaviyo'                                                             as source_system
        , a.audience_type
        , a.audience_id
        , a.audience_name
        , a.segment_definition
        , coalesce(tg.tag_names, cast(array() as array<string>))                                       as tag_names
        , case when a.is_source_deleted then 0 else coalesce(m.member_count, 0) end as current_member_count
        , a.is_source_deleted                                                   as is_source_deleted_flag
        , a.created                                                             as audience_created_datetime_utc
        , a.updated                                                             as audience_updated_datetime_utc
        , 'REVOLUTION'                                                          as platform_account
        , ia.audience_id is not null                                            as is_internal_audience
        , {{ audit_columns() }}
    from audience a
    left join members m
        on m.audience_type = a.audience_type
        and m.audience_id = a.audience_id
    left join tags tg
        on tg.audience_type = a.audience_type
        and tg.audience_id = a.audience_id
    left join internal_audience ia
        on ia.audience_id = a.audience_id

),

unknown_member as (

    select
          cast({{ unknown_member_key() }} as bigint) as audience_key
        , 'Klaviyo' as source_system
        , cast(null as string) as audience_type
        , 'UNKNOWN' as audience_id
        , 'Unknown' as audience_name
        , cast(null as string) as segment_definition
        , cast(null as array<string>) as tag_names
        , cast(null as bigint) as current_member_count
        , false as is_source_deleted_flag
        , cast(null as timestamp) as audience_created_datetime_utc
        , cast(null as timestamp) as audience_updated_datetime_utc
        , cast(null as string) as platform_account
        , false as is_internal_audience
        , current_timestamp() as etl_insert_datetime
        , current_timestamp() as etl_update_datetime

)

select * from final
union all
select * from unknown_member