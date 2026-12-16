{{ config(materialized = 'table') }}

-- DIM_MARKETING_MESSAGE (EDW-112; DIM_CAMPAIGN spec v1.2, Sections 3.6, 3.7, 3.9 and 7.4).
-- One row per Klaviyo message per platform account: a campaign send (message_type SEND) or a flow message
-- (FLOW_MESSAGE). Type 1, current state. Replaces the interim dim_campaign and dim_marketing_flow_message at the
-- PR 2 cutover; until then it runs beside them on the same silver inputs.
--
-- marketing_message_key = xxhash64(<Klaviyo campaign id>) on sends and xxhash64(<flow message id>) on flow messages,
-- the values the interim dim_campaign.campaign_key and dim_marketing_flow_message.marketing_flow_message_key carry
-- today, so fact rows keep their key values through the cutover. A second Klaviyo account (2D4) hashes
-- concat(account, ':', id), because six-character Klaviyo ids can repeat across accounts; only REVOLUTION is in
-- silver today.
--
-- campaign_key is the governed campaign from bridge_campaign_platform: the send's own row, or the flow's row for a
-- flow message. Test and exclusion flags put into gold the rules Marketing applies by hand in its weekly report;
-- ref_marketing_message_override settles the cases the rules get wrong, in either direction.
--
-- EDW-113: a message the source deletes keeps its last row here (is_source_deleted_flag), read back from this table,
-- so a full refresh keeps it too. A message id the events carry that this table has never held gets an inferred
-- member: deleted in source, or late-arriving when its first event is marketing_late_arriving_days old or less.
-- A send is dated by its median delivery, or by Klaviyo's stated send time until it has one.

{%- set message_columns = [
      ['marketing_message_key', 'bigint'], ['source_system', 'string'], ['platform_account', 'string']
    , ['message_type', 'string'], ['klaviyo_campaign_id', 'string'], ['flow_id', 'string']
    , ['flow_message_id', 'string'], ['flow_action_id', 'string'], ['marketing_flow_key', 'bigint']
    , ['campaign_key', 'bigint'], ['message_name', 'string'], ['send_channel', 'string']
    , ['message_purpose', 'string'], ['journey_stage', 'string'], ['tag_names', 'array<string>']
    , ['subject_line', 'string'], ['preview_text', 'string'], ['from_label', 'string']
    , ['message_status', 'string'], ['scheduled_datetime_utc', 'timestamp'], ['send_datetime_utc', 'timestamp']
    , ['is_recipient_local_send', 'boolean'], ['median_delivery_datetime_utc', 'timestamp']
    , ['send_date_key', 'int'], ['send_date_basis', 'string'], ['send_strategy_method', 'string']
    , ['is_smart_sending', 'boolean'], ['is_utm_tracking_added', 'boolean'], ['is_archived', 'boolean']
    , ['is_ab_test', 'boolean'], ['variant_count', 'bigint'], ['is_internal_audience_only', 'boolean']
    , ['is_test_send', 'boolean'], ['exclude_from_reporting', 'boolean'], ['exclusion_reason', 'string']
    , ['message_created_datetime_utc', 'timestamp'], ['message_updated_datetime_utc', 'timestamp']
    , ['record_source_table', 'string']
] %}
{%- set prior = adapter.get_relation(database=this.database, schema=this.schema, identifier=this.identifier) if execute else none %}
{%- set prior_columns = adapter.get_columns_in_relation(prior) | map(attribute='name') | map('lower') | list if prior is not none else [] %}

with

bridge as (

    select
          b.platform_object_type
        , b.platform_object_id
        , b.campaign_key
        , b.campaign_id
        , b.platform_tags
    from {{ ref('bridge_campaign_platform') }} b
    where b.platform = 'KLAVIYO'
      and b.platform_account = 'REVOLUTION'

),

internal_audience as (

    select ia.audience_id
    from {{ ref('ref_internal_audience') }} ia
    where ia.is_active_row = 1
      and ia.platform_account = 'REVOLUTION'

),

message_override as (

    select
          o.message_type
        , o.message_id
        , o.exclude_from_reporting
        , o.exclusion_reason
    from {{ ref('ref_marketing_message_override') }} o
    where o.is_active_row = 1
      and o.platform_account = 'REVOLUTION'

),

dim_date as (

    select d.date_key
    from {{ ref('dim_date') }} d

),

message_event as (

    select
          e.marketing_message_key
        , max(case when e.credited_message_type = 'campaign' then 'SEND' else 'FLOW_MESSAGE' end) as message_type
        , max(e.klaviyo_campaign_id)                                            as klaviyo_campaign_id
        , max(case when e.credited_message_type = 'flow' then e.flow_message_id end) as flow_message_id
        , max(case when e.credited_message_type = 'flow' then e.flow_id end)    as flow_id
        , min(e.event_datetime_utc)                                             as first_event_datetime_utc
        , timestamp_micros(percentile_approx(
              case when e.message_event_type = 'received' and e.credited_message_type = 'campaign'
                   then unix_micros(e.event_datetime_utc) end, 0.5))            as median_delivery_datetime_utc
    from {{ ref('fact_marketing_event') }} e
    where e.credited_message_type is not null
    group by e.marketing_message_key

),

-- Sends -----------------------------------------------------------------------------------------------------------

campaign_message as (

    select
          cm.campaign_id
        , count(*)                                                              as variant_count
        , min_by(lower(cm.channel), cm.created)                                 as send_channel
        , min_by(cm.content_subject, cm.created)                                as subject_line
        , min_by(cm.content_preview_text, cm.created)                           as preview_text
        , min_by(cm.content_from_label, cm.created)                             as from_label
        , min(st.datetime)                                                      as first_send_datetime
    from {{ ref('silver_klaviyo_campaign_message') }} cm
    left join {{ ref('silver_klaviyo_campaign_message_send_time') }} st
        on st.campaign_message_id = cm.id
    group by cm.campaign_id

),

send_audience as (

    select
          cl.campaign_id
        , count(*)                                                              as included_audience_count
        , count(ia.audience_id)                                                 as internal_audience_count
    from {{ ref('silver_klaviyo_campaign_list') }} cl
    left join internal_audience ia
        on ia.audience_id = cl.list_id
    where cl.list_included_or_excluded = 'included'
    group by cl.campaign_id

),

send_base as (

    select
          c.id                                                                  as message_id
        , 'SEND'                                                                as message_type
        , c.id                                                                  as klaviyo_campaign_id
        , cast(null as string)                                                  as flow_id
        , cast(null as string)                                                  as flow_message_id
        , cast(null as string)                                                  as flow_action_id
        , c.name                                                                as message_name
        , cm.send_channel
        , c.status                                                              as message_status
        , c.scheduled                                                           as scheduled_datetime_utc
        , coalesce(c.send_time, cm.first_send_datetime)                         as send_datetime_utc
        , cast(c.send_strategy_options_is_local as boolean)                     as is_recipient_local_send
        , c.send_strategy_method
        , c.send_option_use_smart_sending                                       as is_smart_sending
        , c.tracking_options_is_add_utm                                         as is_utm_tracking_added
        , coalesce(c.archived, false)                                           as is_archived
        , coalesce(cm.variant_count, 0)                                         as variant_count
        , cm.subject_line
        , cm.preview_text
        , cm.from_label
        , coalesce(sa.included_audience_count, 0) > 0
          and sa.internal_audience_count = sa.included_audience_count           as is_internal_audience_only
        -- word "test" (not "a/b test"), or an employee / internal send or resend
        , regexp_replace(lower(c.name), 'a/b test', '') rlike '(^|[^a-z0-9])test([^a-z0-9]|$)'
          or lower(c.name) rlike 'employee|internal (re)?send'                  as is_test_name
        , c.created                                                             as message_created_datetime_utc
        , c.updated                                                             as message_updated_datetime_utc
        , 'silver_klaviyo_campaign'                                             as record_source_table
    from {{ ref('silver_klaviyo_campaign') }} c
    left join campaign_message cm
        on cm.campaign_id = c.id
    left join send_audience sa
        on sa.campaign_id = c.id

),

-- Flow messages ---------------------------------------------------------------------------------------------------

flow_base as (

    select
          fm.id                                                                 as message_id
        , 'FLOW_MESSAGE'                                                        as message_type
        , cast(null as string)                                                  as klaviyo_campaign_id
        , fa.flow_id
        , fm.id                                                                 as flow_message_id
        , fm.flow_action_id
        , fm.name                                                               as message_name
        , lower(fm.channel)                                                     as send_channel
        , fa.status                                                             as message_status
        , cast(null as timestamp)                                               as scheduled_datetime_utc
        , cast(null as timestamp)                                               as send_datetime_utc
        , cast(null as boolean)                                                 as is_recipient_local_send
        , cast(null as string)                                                  as send_strategy_method
        , fa.send_options_use_smart_sending                                     as is_smart_sending
        , cast(fa.tracking_options_add_utm as boolean)                          as is_utm_tracking_added
        , coalesce(f.archived, false)                                           as is_archived
        , 0                                                                     as variant_count
        , fm.content_subject                                                    as subject_line
        , fm.content_preview_text                                               as preview_text
        , fm.content_from_label                                                 as from_label
        , false                                                                 as is_internal_audience_only
        , false                                                                 as is_test_name
        , fm.created                                                            as message_created_datetime_utc
        , fm.updated                                                            as message_updated_datetime_utc
        , 'silver_klaviyo_flow_message'                                         as record_source_table
    from {{ ref('silver_klaviyo_flow_message') }} fm
    left join {{ ref('silver_klaviyo_flow_action') }} fa
        on fa.id = fm.flow_action_id
    left join {{ ref('silver_klaviyo_flow') }} f
        on f.id = fa.flow_id

),

message_base as (

    select * from send_base
    union all
    select * from flow_base

),

resolved as (

    select
          mb.*
        , coalesce(b.campaign_key, {{ unknown_member_key() }})                  as campaign_key
        , coalesce(b.campaign_id, 'UNCLASSIFIED')                               as campaign_id
        , coalesce(b.platform_tags, cast(array() as array<string>))             as tag_names
        , transform(coalesce(b.platform_tags, cast(array() as array<string>)), t -> lower(trim(t))) as tags_normalized
        , o.exclude_from_reporting                                              as override_exclude
        , o.exclusion_reason                                                    as override_reason
        , case when mb.message_type = 'SEND' then me.median_delivery_datetime_utc end as median_delivery_datetime_utc
        , case when mb.message_type = 'SEND' then
            cast(from_utc_timestamp(coalesce(me.median_delivery_datetime_utc, mb.send_datetime_utc), 'America/Chicago') as date)
          end                                                                   as send_date
    from message_base mb
    left join message_event me
        on me.marketing_message_key = {{ generate_surrogate_key(['mb.message_id']) }}
    left join bridge b
        on b.platform_object_type = case when mb.message_type = 'SEND' then 'SEND' else 'FLOW' end
        and b.platform_object_id = case when mb.message_type = 'SEND' then mb.klaviyo_campaign_id else mb.flow_id end
    left join message_override o
        on o.message_type = mb.message_type
        and o.message_id = mb.message_id

),

final as (

    select
          {{ generate_surrogate_key(['r.message_id']) }}                        as marketing_message_key
        , 'Klaviyo'                                                             as source_system
        , 'REVOLUTION'                                                          as platform_account
        , r.message_type
        , r.klaviyo_campaign_id
        , r.flow_id
        , r.flow_message_id
        , r.flow_action_id
        , case
            when r.message_type = 'FLOW_MESSAGE' and r.flow_id is not null then {{ generate_surrogate_key(['r.flow_id']) }}
            when r.message_type = 'FLOW_MESSAGE' then cast({{ unknown_member_key() }} as bigint)
          end                                                                   as marketing_flow_key
        , r.campaign_key
        , r.message_name
        , r.send_channel
        , case
            when array_contains(r.tags_normalized, 'transactional') then 'TRANSACTIONAL'
            when array_contains(r.tags_normalized, 'admin') then 'ADMIN'
            when r.campaign_id = 'TRANSACTIONAL' then 'TRANSACTIONAL'
            else 'MARKETING'
          end                                                                   as message_purpose
        , case when r.message_type = 'FLOW_MESSAGE' then
            array_min(filter(
                transform(r.tags_normalized, t -> case when startswith(t, 'stage_') then upper(substr(t, 7)) end),
                s -> s in ('AWARENESS', 'CONSIDERATION', 'ACQUISITION', 'EXPANSION', 'RETENTION', 'LOYALTY')))
          end                                                                   as journey_stage
        , r.tag_names
        , r.subject_line
        , r.preview_text
        , r.from_label
        , r.message_status
        , r.scheduled_datetime_utc
        , r.send_datetime_utc
        , r.is_recipient_local_send
        , r.median_delivery_datetime_utc
        , case
            when r.message_type = 'SEND' then coalesce(dd.date_key, {{ unknown_member_key() }})
          end                                                                   as send_date_key
        , case
            when r.message_type <> 'SEND' or dd.date_key is null then null
            when r.median_delivery_datetime_utc is not null then 'MEDIAN_DELIVERY'
            else 'KLAVIYO_STATED'
          end                                                                   as send_date_basis
        , r.send_strategy_method
        , r.is_smart_sending
        , r.is_utm_tracking_added
        , r.is_archived
        , r.variant_count > 1                                                   as is_ab_test
        , r.variant_count
        , r.is_internal_audience_only
        -- an override row wins outright: exclude_from_reporting false keeps a send the rules would drop
        , case
            when r.override_exclude = false then false
            else r.is_internal_audience_only or r.is_test_name or coalesce(r.override_reason = 'OVERRIDE_TEST', false)
          end                                                                   as is_test_send
        , case
            when r.override_exclude is not null then r.override_exclude
            else r.is_internal_audience_only or r.is_test_name
          end                                                                   as exclude_from_reporting
        , case
            when r.override_exclude = true then r.override_reason
            when r.override_exclude = false then null
            when r.is_internal_audience_only then 'INTERNAL_AUDIENCE'
            when r.is_test_name then 'TEST_NAME'
          end                                                                   as exclusion_reason
        , r.message_created_datetime_utc
        , r.message_updated_datetime_utc
        , r.record_source_table
        , false                                                                 as is_source_deleted_flag
        , false                                                                 as is_late_arriving_flag
        , {{ audit_columns() }}
    from resolved r
    left join dim_date dd
        on dd.date_key = cast(date_format(r.send_date, 'yyyyMMdd') as int)

),

{% if prior is not none %}
-- messages this table held that silver no longer has
kept as (

    select
        {%- for c in message_columns %}
        {{ ', ' if not loop.first else '  ' }}{% if c[0] in prior_columns %}p.{{ c[0] }}{% else %}cast(null as {{ c[1] }}) as {{ c[0] }}{% endif %}
        {%- endfor %}
        , true                                                                  as is_source_deleted_flag
        , false                                                                 as is_late_arriving_flag
        , {{ audit_columns() }}
    from {{ prior }} p
    left anti join final f
        on f.marketing_message_key = p.marketing_message_key
    where p.marketing_message_key <> {{ unknown_member_key() }}
      and p.record_source_table <> 'fact_marketing_event'

),
{% endif %}

known_message as (

    select f.marketing_message_key from final f
    {% if prior is not none %}
    union all
    select k.marketing_message_key from kept k
    {% endif %}

),

known_flow as (

    select distinct f.marketing_flow_key
    from {{ ref('dim_marketing_flow') }} f

),

inferred as (

    select
          me.marketing_message_key
        , 'Klaviyo'                                                             as source_system
        , 'REVOLUTION'                                                          as platform_account
        , me.message_type
        , me.klaviyo_campaign_id
        , me.flow_id
        , me.flow_message_id
        , cast(null as string)                                                  as flow_action_id
        , case when me.message_type = 'FLOW_MESSAGE'
               then coalesce(kf.marketing_flow_key, cast({{ unknown_member_key() }} as bigint)) end as marketing_flow_key
        , cast({{ unknown_member_key() }} as bigint)                            as campaign_key
        , case when me.first_event_datetime_utc < current_timestamp() - interval {{ var('marketing_late_arriving_days') }} days
               then 'Deleted in source' else 'Not yet in source' end            as message_name
        , cast(null as string)                                                  as send_channel
        , 'UNKNOWN'                                                             as message_purpose
        , cast(null as string)                                                  as journey_stage
        , cast(null as array<string>)                                           as tag_names
        , cast(null as string)                                                  as subject_line
        , cast(null as string)                                                  as preview_text
        , cast(null as string)                                                  as from_label
        , cast(null as string)                                                  as message_status
        , cast(null as timestamp)                                               as scheduled_datetime_utc
        , cast(null as timestamp)                                               as send_datetime_utc
        , cast(null as boolean)                                                 as is_recipient_local_send
        , cast(null as timestamp)                                               as median_delivery_datetime_utc
        , case when me.message_type = 'SEND' then cast({{ unknown_member_key() }} as int) end as send_date_key
        , cast(null as string)                                                  as send_date_basis
        , cast(null as string)                                                  as send_strategy_method
        , cast(null as boolean)                                                 as is_smart_sending
        , cast(null as boolean)                                                 as is_utm_tracking_added
        , cast(null as boolean)                                                 as is_archived
        , false                                                                 as is_ab_test
        , 0                                                                     as variant_count
        , false                                                                 as is_internal_audience_only
        , false                                                                 as is_test_send
        , false                                                                 as exclude_from_reporting
        , cast(null as string)                                                  as exclusion_reason
        , cast(null as timestamp)                                               as message_created_datetime_utc
        , cast(null as timestamp)                                               as message_updated_datetime_utc
        , 'fact_marketing_event'                                                as record_source_table
        , me.first_event_datetime_utc < current_timestamp() - interval {{ var('marketing_late_arriving_days') }} days
                                                                                as is_source_deleted_flag
        , me.first_event_datetime_utc >= current_timestamp() - interval {{ var('marketing_late_arriving_days') }} days
                                                                                as is_late_arriving_flag
        , {{ audit_columns() }}
    from message_event me
    left anti join known_message km
        on km.marketing_message_key = me.marketing_message_key
    left join known_flow kf
        on kf.marketing_flow_key = xxhash64(me.flow_id)

),

unknown_member as (

    select
          cast({{ unknown_member_key() }} as bigint)   as marketing_message_key
        , 'Klaviyo'                                    as source_system
        , cast(null as string)                         as platform_account
        , 'UNKNOWN'                                    as message_type
        , cast(null as string)                         as klaviyo_campaign_id
        , cast(null as string)                         as flow_id
        , cast(null as string)                         as flow_message_id
        , cast(null as string)                         as flow_action_id
        , cast({{ unknown_member_key() }} as bigint)   as marketing_flow_key
        , cast({{ unknown_member_key() }} as bigint)   as campaign_key
        , 'Unknown'                                    as message_name
        , cast(null as string)                         as send_channel
        , 'UNKNOWN'                                    as message_purpose
        , cast(null as string)                         as journey_stage
        , cast(null as array<string>)                  as tag_names
        , cast(null as string)                         as subject_line
        , cast(null as string)                         as preview_text
        , cast(null as string)                         as from_label
        , cast(null as string)                         as message_status
        , cast(null as timestamp)                      as scheduled_datetime_utc
        , cast(null as timestamp)                      as send_datetime_utc
        , cast(null as boolean)                        as is_recipient_local_send
        , cast(null as timestamp)                      as median_delivery_datetime_utc
        , cast({{ unknown_member_key() }} as int)      as send_date_key
        , cast(null as string)                         as send_date_basis
        , cast(null as string)                         as send_strategy_method
        , cast(null as boolean)                        as is_smart_sending
        , cast(null as boolean)                        as is_utm_tracking_added
        , cast(null as boolean)                        as is_archived
        , false                                        as is_ab_test
        , 0                                            as variant_count
        , false                                        as is_internal_audience_only
        , false                                        as is_test_send
        , false                                        as exclude_from_reporting
        , cast(null as string)                         as exclusion_reason
        , cast(null as timestamp)                      as message_created_datetime_utc
        , cast(null as timestamp)                      as message_updated_datetime_utc
        , 'Manual Seed'                                as record_source_table
        , false                                        as is_source_deleted_flag
        , false                                        as is_late_arriving_flag
        , current_timestamp()                          as etl_insert_datetime
        , current_timestamp()                          as etl_update_datetime

)

select * from final
{% if prior is not none %}
union all
select * from kept
{% endif %}
union all
select * from inferred
union all
select * from unknown_member