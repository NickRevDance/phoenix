{{ config(materialized = 'table') }}

-- One row per source account, source, medium, campaign value and GA4 channel group seen on a GA4 session or a Klaviyo
-- onsite event. The governed channel and campaign are resolved here, so a rule or alias fix restates every reader.

{%- set no_campaign_values = "('(organic)', '(direct)', '(referral)', '(ai-assistant)', '(not set)')" %}

with

seen as (

    -- a session takes its first event's source
    select
          s.property_code                                                       as platform_account
        , s.session_source                                                      as source
        , s.session_medium                                                      as medium
        , s.session_campaign_value                                              as campaign_value
        , s.ga4_default_channel_group                                           as channel_group
        , min(to_date(from_utc_timestamp(e.event_datetime_utc, 'America/Chicago'))) as first_seen_date
        , max(to_date(from_utc_timestamp(e.event_datetime_utc, 'America/Chicago'))) as last_seen_date
        , count(*)                                                              as row_count
    from {{ ref('silver_stage_ga4_session') }} s
    inner join {{ ref('silver_ga4_events') }} e
        on e.digital_event_key = s.first_event_key
    group by all

    union all

    -- an event with no session keeps its own value
    select
          e.property_code
        , e.session_source
        , e.session_medium
        , e.session_campaign_value
        , e.ga4_default_channel_group
        , min(to_date(from_utc_timestamp(e.event_datetime_utc, 'America/Chicago')))
        , max(to_date(from_utc_timestamp(e.event_datetime_utc, 'America/Chicago')))
        , count(*)
    from {{ ref('silver_ga4_events') }} e
    where e.user_pseudo_id is null
       or e.ga_session_id is null
    group by all

    union all

    select
          e.platform_account
        , e.utm_source
        , e.utm_medium
        , e.utm_campaign
        , '(none)'
        , min(e.event_date)
        , max(e.event_date)
        , count(*)
    from {{ ref('fact_marketing_event') }} e
    inner join {{ ref('dim_marketing_event_type') }} t
        on t.marketing_event_type_key = e.marketing_event_type_key
    where t.event_category = 'ONSITE'
      and coalesce(nullif(trim(e.utm_source), ''), nullif(trim(e.utm_medium), ''), nullif(trim(e.utm_campaign), '')) is not null
    group by all

),

traffic_source as (

    select
          {{ digital_traffic_source_key('s.platform_account', 's.source', 's.medium', 's.campaign_value', 's.channel_group') }} as traffic_source_key
        , s.platform_account
        , {{ digital_tag('s.source') }}                                         as source
        , {{ digital_tag('s.medium') }}                                         as medium
        , {{ digital_tag('s.campaign_value') }}                                 as campaign_value
        , coalesce(max_by(nullif(trim({{ redact_email('s.campaign_value') }}), ''), s.row_count), '(not set)') as campaign_value_display
        , coalesce(max_by(nullif(trim(s.channel_group), ''), s.row_count), '(not set)') as ga4_default_channel_group
        , min(s.first_seen_date)                                                as first_seen_date
        , max(s.last_seen_date)                                                 as last_seen_date
    from seen s
    group by 1, 2, 3, 4, 5

),

-- the Klaviyo account a row's message names are matched in
account as (

    select
          t.*
        , coalesce(p.klaviyo_platform_account, t.platform_account)              as klaviyo_platform_account
    from traffic_source t
    left join {{ ref('dim_digital_property') }} p
        on p.property_code = t.platform_account
        and t.ga4_default_channel_group <> '(none)'

),

channel as (

    select
          a.traffic_source_key
        , r.rule_priority
        , r.marketing_channel_code
    from account a
    inner join {{ ref('ref_digital_channel_rule') }} r
        on (r.match_source is null
            or case r.match_type when 'EXACT' then a.source = r.match_source else a.source rlike r.match_source end)
        and (r.match_medium is null
            or case r.match_type when 'EXACT' then a.medium = r.match_medium else a.medium rlike r.match_medium end)
        and (r.match_ga4_channel_group is null
            or case r.match_type
                 when 'EXACT' then lower(a.ga4_default_channel_group) = r.match_ga4_channel_group
                 else lower(a.ga4_default_channel_group) rlike r.match_ga4_channel_group
               end)
    qualify row_number() over (partition by a.traffic_source_key order by r.rule_priority) = 1

),

klaviyo_object as (

    select
          b.platform_account
        , b.platform_object_type
        , b.platform_object_id
        , b.is_pre_register
    from {{ ref('bridge_campaign_platform') }} b
    where b.platform = 'KLAVIYO'

),

-- inferred members carry a placeholder name, so they are left out
message_name as (

    select
          m.platform_account
        , lower(trim(m.message_name))                                           as message_name
        , count(*)                                                              as message_count
        , count(distinct m.campaign_key)                                        as campaign_count
        , min(m.campaign_key)                                                   as campaign_key
        , min(m.marketing_message_key)                                          as marketing_message_key
        , bool_and(k.is_pre_register)                                           as is_pre_register
    from {{ ref('dim_marketing_message') }} m
    left join klaviyo_object k
        on k.platform_account = m.platform_account
        and k.platform_object_type = case m.message_type when 'SEND' then 'SEND' else 'FLOW' end
        and k.platform_object_id = case m.message_type when 'SEND' then m.klaviyo_campaign_id else m.flow_id end
    where m.marketing_message_key <> {{ unknown_member_key() }}
      and m.record_source_table <> 'fact_marketing_event'
      and nullif(trim(m.message_name), '') is not null
    group by m.platform_account, lower(trim(m.message_name))

),

utm_value as (

    select
          b.platform_object_id                                                  as campaign_value
        , count(distinct b.campaign_key)                                        as campaign_count
        , min(b.campaign_key)                                                   as campaign_key
        , case when count(distinct b.link_method) = 1 then min(b.link_method) end as link_method
        , case when count(distinct b.platform) = 1 then min(b.platform) end     as paid_platform
        , bool_and(b.is_pre_register)                                           as is_pre_register
    from {{ ref('bridge_campaign_platform') }} b
    where b.platform_object_type = 'UTM_CAMPAIGN'
    group by b.platform_object_id

),

resolved as (

    select
          a.*
        , case
            when a.campaign_value in {{ no_campaign_values }} then {{ default_member_key() }}
            when a.source = 'klaviyo' then case when mn.campaign_count = 1 then mn.campaign_key end
            else case when u.campaign_count = 1 then u.campaign_key end
          end                                                                   as resolved_campaign_key
        , case
            when a.campaign_value in {{ no_campaign_values }} then 'NO_CAMPAIGN_VALUE'
            when a.source = 'klaviyo' then
                case when mn.campaign_count = 1 then 'MESSAGE_NAME' when mn.campaign_count > 1 then 'AMBIGUOUS' else 'UNRESOLVED' end
            when u.campaign_count > 1 then 'AMBIGUOUS'
            when u.campaign_count = 1 then u.link_method
            else 'UNRESOLVED'
          end                                                                   as campaign_link_method
        , case
            when a.source = 'klaviyo' and a.campaign_value not in {{ no_campaign_values }} and mn.message_count = 1
            then mn.marketing_message_key
          end                                                                   as resolved_message_key
        , case when a.source <> 'klaviyo' then u.paid_platform end              as paid_platform
        , case
            when a.campaign_value in {{ no_campaign_values }} then null
            when a.source = 'klaviyo' then mn.is_pre_register
            else u.is_pre_register
          end                                                                   as is_pre_register
    from account a
    left join message_name mn
        on a.source = 'klaviyo'
        and mn.platform_account = a.klaviyo_platform_account
        and mn.message_name = a.campaign_value
    left join utm_value u
        on a.source <> 'klaviyo'
        and u.campaign_value = a.campaign_value

),

final as (

    select
          r.traffic_source_key
        , r.platform_account
        , r.source
        , r.medium
        , r.campaign_value
        , r.campaign_value_display
        , r.ga4_default_channel_group
        , coalesce(mc.marketing_channel_key, {{ unknown_member_key() }})        as marketing_channel_key
        , coalesce(mc.marketing_channel_code, 'UNKNOWN')                        as marketing_channel_code
        , c.rule_priority                                                       as channel_rule_priority
        , coalesce(r.resolved_campaign_key, {{ unknown_member_key() }})         as campaign_key
        , coalesce(dc.campaign_id, 'UNCLASSIFIED')                              as campaign_id
        , r.campaign_link_method
        , coalesce(r.resolved_message_key, {{ unknown_member_key() }})          as marketing_message_key
        , r.paid_platform
        , case
            when r.campaign_value in ('(organic)', '(direct)', '(referral)', '(ai-assistant)') then 'UNTAGGED'
            when r.source = '(not set)' and r.medium = '(not set)' then 'UNTAGGED'
            when r.campaign_value = '(not set)' then 'TAGGED_NO_CAMPAIGN'
            when r.resolved_campaign_key not in ({{ default_member_key() }}, {{ unknown_member_key() }}) then 'TAGGED_RESOLVED'
            else 'TAGGED_UNRESOLVED'
          end                                                                   as tagging_status
        -- the three UTM token columns wait on DIM_CAMPAIGN build item 3
        , cast(null as string)                                                  as utm_audience_type
        , cast(null as date)                                                    as utm_launch_date
        , cast(null as boolean)                                                 as is_utm_full_pattern
        , r.is_pre_register
        , r.first_seen_date
        , r.last_seen_date
        , 'silver_ga4_events, fact_marketing_event'                             as record_source_table
        , {{ audit_columns() }}
    from resolved r
    left join channel c
        on c.traffic_source_key = r.traffic_source_key
    left join {{ ref('dim_marketing_channel') }} mc
        on mc.marketing_channel_code = c.marketing_channel_code
    left join {{ ref('v_dim_campaign_current') }} dc
        on dc.campaign_key = r.resolved_campaign_key

),

reserved_member as (

    select
          cast(m.traffic_source_key as bigint)                                  as traffic_source_key
        , cast(null as string)                                                  as platform_account
        , m.member_label                                                        as source
        , m.member_label                                                        as medium
        , m.member_label                                                        as campaign_value
        , m.member_label                                                        as campaign_value_display
        , m.member_label                                                        as ga4_default_channel_group
        , cast({{ unknown_member_key() }} as bigint)                            as marketing_channel_key
        , 'UNKNOWN'                                                             as marketing_channel_code
        , cast(null as int)                                                     as channel_rule_priority
        , cast(m.traffic_source_key as bigint)                                  as campaign_key
        , m.campaign_id
        , m.campaign_link_method
        , cast({{ unknown_member_key() }} as bigint)                            as marketing_message_key
        , cast(null as string)                                                  as paid_platform
        , 'UNTAGGED'                                                            as tagging_status
        , cast(null as string)                                                  as utm_audience_type
        , cast(null as date)                                                    as utm_launch_date
        , cast(null as boolean)                                                 as is_utm_full_pattern
        , cast(null as boolean)                                                 as is_pre_register
        , cast(null as date)                                                    as first_seen_date
        , cast(null as date)                                                    as last_seen_date
        , 'Reserved member'                                                     as record_source_table
        , {{ audit_columns() }}
    from values
          ({{ default_member_key() }}, 'NO_TRAFFIC_SOURCE', 'NO_CAMPAIGN', 'NO_CAMPAIGN_VALUE')
        , ({{ unknown_member_key() }}, 'UNKNOWN', 'UNCLASSIFIED', 'UNRESOLVED')
        as m(traffic_source_key, member_label, campaign_id, campaign_link_method)

)

select * from final
union all
select * from reserved_member
