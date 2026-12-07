{{ config(
    materialized = 'incremental',
    unique_key = 'campaign_recipient_audience_key',
    incremental_strategy = 'merge',
    on_schema_change = 'sync_all_columns',
    merge_exclude_columns = ['etl_insert_datetime']
) }}

-- Lists and segments Klaviyo credits each recipient to on a campaign send (event property group_ids).
-- Only message events carry group_ids, so the audience is resolved per campaign + recipient and any of that
-- recipient's campaign events (opens, clicks, conversions) join on marketing_message_key + marketing_profile_key.
-- A few 2025 rows hold Python-style "['id']" elements, so brackets and quotes are stripped before splitting.

with

event as (

    select
          coalesce(e.campaign_id, e.attributed_campaign_id)                     as campaign_id
        , e.person_id
        , e._fivetran_synced
        , filter(
            flatten(transform(from_json(cast(e.property_group_ids as string), 'array<string>'),
                              x -> split(translate(x, concat('[] ', chr(39)), ''), ','))),
            x -> x <> '')                                                       as group_ids
    from {{ ref('silver_klaviyo_event') }} e
    where e.property_group_ids is not null
      and coalesce(e.campaign_id, e.attributed_campaign_id) is not null
      and e.person_id is not null
    {% if is_incremental() %}
      and e._fivetran_synced > (select max(t.source_synced_datetime) from {{ this }} t)
    {% endif %}

),

recipient_audience as (

    select
          ev.campaign_id
        , ev.person_id
        , g.audience_id
        , max(ev._fivetran_synced)                                              as source_synced_datetime
    from event ev
    lateral view explode(ev.group_ids) g as audience_id
    group by ev.campaign_id, ev.person_id, g.audience_id

),

audience as (

    select
          a.audience_key
        , a.audience_id
        , a.audience_type
    from {{ ref('dim_audience') }} a
    where a.audience_key <> {{ unknown_member_key() }}

),

final as (

    select
          xxhash64(ra.campaign_id, ra.person_id, ra.audience_id)                as campaign_recipient_audience_key
        , 'Klaviyo'                                                             as source_system
        -- the Klaviyo send: dim_marketing_message key (DIM_CAMPAIGN spec 15.2), same values as the old campaign_key
        , xxhash64(ra.campaign_id)                                              as marketing_message_key
        , ra.campaign_id                                                        as klaviyo_campaign_id
        , xxhash64(ra.person_id)                                                as marketing_profile_key
        , ra.person_id                                                          as profile_id
        -- audiences deleted in Klaviyo before the sync captured them land on the unknown member
        , coalesce(a.audience_key, {{ unknown_member_key() }})                  as audience_key
        , ra.audience_id
        , a.audience_type
        , a.audience_key is not null                                            as is_audience_known
        , ra.source_synced_datetime
        , {{ audit_columns() }}
    from recipient_audience ra
    left join audience a
        on a.audience_id = ra.audience_id

)

select * from final