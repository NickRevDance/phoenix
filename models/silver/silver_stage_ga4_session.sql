{{ config(materialized = 'table') }}

-- One row per GA4 session: the attributes of its first event, its first page view and GA4's engaged flag. Names the
-- event map excludes are left out, so a session that holds nothing else has no row.

with

event_name as (

    select
          n.event_name
        , m.digital_event_type_code
        , coalesce(m.load_rule, 'LOAD')                                         as load_rule
    from (select distinct e.event_name from {{ ref('silver_ga4_events') }} e) n
    left join {{ ref('ref_digital_event_name_map') }} m
        on m.source_system = 'GA4'
        and ((m.match_type = 'EXACT' and m.source_event_name = n.event_name)
          or (m.match_type = 'REGEX' and n.event_name rlike m.source_event_name))
    qualify row_number() over (partition by n.event_name order by m.match_type) = 1

),

session_event as (

    select
          e.digital_event_key
        , e.property_code
        , e.user_pseudo_id
        , e.ga_session_id
        , e.ga_session_number
        , e.session_engaged
        , n.digital_event_type_code
        , struct(e.event_timestamp, e.batch_page_id, e.batch_ordering_id, e.batch_event_index, e.digital_event_key) as event_order
        , e.session_source
        , e.session_medium
        , e.session_campaign_value
        , e.ga4_default_channel_group
        , e.session_manual_campaign_id
        , e.session_content
        , e.session_term
        , e.device_category
        , e.device_operating_system
        , e.device_browser
        , e.geo_country
        , e.geo_region
    from {{ ref('silver_ga4_events') }} e
    inner join event_name n
        on n.event_name = e.event_name
    where n.load_rule = 'LOAD'
      and e.user_pseudo_id is not null
      and e.ga_session_id is not null

),

session_summary as (

    select
          s.property_code
        , s.user_pseudo_id
        , s.ga_session_id
        , min_by(s.digital_event_key, s.event_order)                            as first_event_key
        , min_by(s.digital_event_key, s.event_order) filter (where s.digital_event_type_code = 'PAGE_VIEW') as landing_event_key
        , coalesce(bool_or(s.session_engaged = '1'), false)                     as is_engaged_session_flag
        , count(distinct {{ digital_tag('s.session_source') }})                 as session_source_count
    from session_event s
    group by s.property_code, s.user_pseudo_id, s.ga_session_id

)

select
      xxhash64(s.property_code, s.user_pseudo_id, s.ga_session_id)              as digital_session_key
    , xxhash64(s.property_code, s.user_pseudo_id)                               as digital_visitor_key
    , s.property_code
    , s.user_pseudo_id
    , s.ga_session_id
    , f.ga_session_number
    , s.first_event_key
    , s.landing_event_key
    , s.is_engaged_session_flag
    , s.session_source_count
    , {{ digital_traffic_source_key('s.property_code', 'f.session_source', 'f.session_medium', 'f.session_campaign_value', 'f.ga4_default_channel_group') }} as traffic_source_key
    , {{ redact_email('f.session_source') }}                                    as session_source
    , {{ redact_email('f.session_medium') }}                                    as session_medium
    , {{ redact_email('f.session_campaign_value') }}                            as session_campaign_value
    , f.ga4_default_channel_group
    , f.session_manual_campaign_id
    , {{ redact_email('f.session_content') }}                                   as session_content
    , {{ redact_email('f.session_term') }}                                      as session_term
    , f.device_category
    , f.device_operating_system
    , f.device_browser
    , f.geo_country
    , f.geo_region
    , {{ audit_columns() }}
from session_summary s
inner join session_event f
    on f.digital_event_key = s.first_event_key
