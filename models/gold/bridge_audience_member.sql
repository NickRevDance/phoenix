{{ config(materialized = 'table') }}

-- Current members of every Klaviyo list and segment, one row per audience and profile (EDW-113). Klaviyo holds
-- current members only; net size by day is in fact_audience_size_daily.

with

member as (

    select
          'list'                                                                as audience_type
        , lp.list_id                                                            as audience_id
        , lp.person_id                                                          as profile_id
        , lp.joined_group_at                                                    as joined_datetime_utc
        , 'silver_klaviyo_list_person'                                          as record_source_table
    from {{ ref('silver_klaviyo_list_person') }} lp

    union all

    -- Klaviyo gives no join time for a segment
    select
          'segment'                                                             as audience_type
        , sp.segment_id                                                         as audience_id
        , sp.person_id                                                          as profile_id
        , cast(null as timestamp)                                               as joined_datetime_utc
        , 'silver_klaviyo_segment_person'                                       as record_source_table
    from {{ ref('silver_klaviyo_segment_person') }} sp

),

audience as (

    select
          a.audience_key
        , a.audience_type
        , a.audience_id
        , a.platform_account
    from {{ ref('dim_audience') }} a
    where a.audience_key <> {{ unknown_member_key() }}
      and not a.is_source_deleted_flag

),

profile as (

    select
          p.marketing_profile_key
        , p.profile_id
        , p.customer_key
    from {{ ref('dim_marketing_profile') }} p
    where p.marketing_profile_key <> {{ unknown_member_key() }}

),

final as (

    select
          {{ generate_surrogate_key(['m.audience_id', 'm.profile_id']) }}       as audience_member_key
        , 'Klaviyo'                                                             as source_system
        , a.platform_account
        , a.audience_key
        , coalesce(p.marketing_profile_key, {{ unknown_member_key() }})         as marketing_profile_key
        , coalesce(p.customer_key, {{ unknown_member_key() }})                  as customer_key
        , m.audience_type
        , m.joined_datetime_utc
        , m.record_source_table
        , {{ audit_columns() }}
    from member m
    inner join audience a
        on a.audience_type = m.audience_type
        and a.audience_id = m.audience_id
    left join profile p
        on p.profile_id = m.profile_id

)

select * from final
