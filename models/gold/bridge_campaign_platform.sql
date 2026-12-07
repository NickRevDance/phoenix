{{ config(materialized = 'table') }}

-- BRIDGE_CAMPAIGN_PLATFORM (EDW-112; DIM_CAMPAIGN spec v1.2, Sections 3.3, 3.4 and 7.3).
-- One row per platform object (Klaviyo send and flow, Salesforce campaign, paid utm_campaign value, BigCommerce
-- promotion), resolved to a governed campaign through ref_campaign_alias. Type 1, rebuilt on every run, so a
-- corrected alias restates every fact that resolves through it.
--
-- Resolution: every active alias that matches an object is a candidate. The lowest rule_rank wins (R0 OBJECT_ID
-- through R6 PROGRAM_TAG); within NAME_CONTAINS and UTM_PREFIX the longest match wins. Exactly one campaign at the
-- winning rule resolves; two or more is AMBIGUOUS and no candidate is UNRESOLVED, both campaign_key -1.
--
-- Inputs are read from silver (and fact_marketing_event, dim_promotion) rather than from the platform dimensions,
-- because dim_marketing_flow and dim_crm_campaign take campaign_key from this bridge.

with

alias as (

    select a.*
    from {{ ref('ref_campaign_alias') }} a
    where a.is_active_alias = 1

),

-- Klaviyo sends ---------------------------------------------------------------------------------------------------

campaign_tag as (

    select
          ct.campaign_id
        , array_sort(collect_set(t.name))                                       as tag_names
    from {{ ref('silver_klaviyo_campaign_tag') }} ct
    inner join {{ ref('silver_klaviyo_tags') }} t
        on t.id = ct.tag_id
    group by ct.campaign_id

),

campaign_send_time as (

    select
          cm.campaign_id
        , min(st.datetime)                                                      as first_send_datetime
    from {{ ref('silver_klaviyo_campaign_message') }} cm
    left join {{ ref('silver_klaviyo_campaign_message_send_time') }} st
        on st.campaign_message_id = cm.id
    group by cm.campaign_id

),

send_object as (

    select
          'KLAVIYO'                                                             as platform
        , 'REVOLUTION'                                                          as platform_account
        , 'SEND'                                                                as platform_object_type
        , c.id                                                                  as platform_object_id
        , c.name                                                                as platform_object_name
        , coalesce(tg.tag_names, cast(array() as array<string>))                as platform_tags
        , cast(null as string)                                                  as platform_parent_name
        , cast(null as string)                                                  as platform_object_code
        , to_date(coalesce(c.send_time, st.first_send_datetime, c.created))     as platform_first_date
        , to_date(coalesce(c.send_time, st.first_send_datetime, c.created))     as platform_last_date
        , false                                                                 as is_live_flow
        , 'silver_klaviyo_campaign'                                             as record_source_table
    from {{ ref('silver_klaviyo_campaign') }} c
    left join campaign_tag tg
        on tg.campaign_id = c.id
    left join campaign_send_time st
        on st.campaign_id = c.id

),

-- Klaviyo flows: every flow dim_marketing_flow carries (snapshot keys), Type 1 values from the current stage row -----

flow_latest as (

    select snap_f.*
    from {{ ref('silver_snapshot_dim_marketing_flow') }} snap_f
    qualify row_number() over (partition by snap_f.marketing_flow_key order by snap_f.effective_start_datetime desc) = 1

),

flow_object as (

    select
          'KLAVIYO'                                                             as platform
        , 'REVOLUTION'                                                          as platform_account
        , 'FLOW'                                                                as platform_object_type
        , f.flow_id                                                             as platform_object_id
        , coalesce(stg.flow_name, f.flow_name)                                  as platform_object_name
        , coalesce(case when stg.marketing_flow_key is not null then stg.tag_names else f.tag_names end,
                   cast(array() as array<string>))                              as platform_tags
        , cast(null as string)                                                  as platform_parent_name
        , cast(null as string)                                                  as platform_object_code
        , to_date(coalesce(stg.flow_created_datetime_utc, f.flow_created_datetime_utc)) as platform_first_date
        , to_date(coalesce(stg.flow_updated_datetime_utc, f.flow_updated_datetime_utc)) as platform_last_date
        , coalesce(lower(stg.flow_status) = 'live', false)                      as is_live_flow
        , 'silver_snapshot_dim_marketing_flow'                                  as record_source_table
    from flow_latest f
    left join {{ ref('silver_stage_dim_marketing_flow') }} stg
        on stg.marketing_flow_key = f.marketing_flow_key

),

-- Salesforce campaigns --------------------------------------------------------------------------------------------

sfdc_object as (

    select
          'SALESFORCE'                                                          as platform
        , 'REVOLUTION'                                                          as platform_account
        , 'CAMPAIGN'                                                            as platform_object_type
        , c.Id                                                                  as platform_object_id
        , c.Name                                                                as platform_object_name
        , cast(null as array<string>)                                           as platform_tags
        , p.Name                                                                as platform_parent_name
        , cast(null as string)                                                  as platform_object_code
        , cast(c.StartDate as date)                                             as platform_first_date
        , cast(coalesce(c.EndDate, c.StartDate) as date)                        as platform_last_date
        , false                                                                 as is_live_flow
        , 'silver_sfdc_campaign'                                                as record_source_table
    from {{ ref('silver_sfdc_campaign') }} c
    left join {{ ref('silver_sfdc_campaign') }} p
        on p.Id = c.ParentId
    where c.IsDeleted = false

),

-- Paid utm_campaign values (Klaviyo onsite and form events after an ad click) -------------------------------------

paid_event as (

    select
          case
            when lower(trim(e.utm_source)) in ('instagram', 'ig', 'fb', 'facebook', 'an', 'meta', 'fb-sitelink') then 'META'
            when lower(trim(e.utm_source)) = 'pinterest' then 'PINTEREST'
            when lower(trim(e.utm_source)) = 'google' then 'GOOGLE'
            else 'PAID_OTHER'
          end                                                                   as platform
        , lower(trim(e.utm_campaign))                                           as platform_object_id
        , trim(e.utm_campaign)                                                  as utm_campaign
        , e.event_date
    from {{ ref('fact_marketing_event') }} e
    where nullif(trim(e.utm_campaign), '') is not null
      and coalesce(lower(trim(e.utm_source)), '') <> 'klaviyo'
      and (lower(e.utm_medium) like '%paid%' or lower(e.utm_medium) like '%cpc%')

),

paid_spelling as (

    select
          pe.platform
        , pe.platform_object_id
        , pe.utm_campaign
        , count(*)                                                              as event_count
        , min(pe.event_date)                                                    as first_date
        , max(pe.event_date)                                                    as last_date
    from paid_event pe
    group by pe.platform, pe.platform_object_id, pe.utm_campaign

),

paid_object as (

    select
          ps.platform
        , 'REVOLUTION'                                                          as platform_account
        , 'UTM_CAMPAIGN'                                                        as platform_object_type
        , ps.platform_object_id
        , max_by(ps.utm_campaign, ps.event_count)                               as platform_object_name
        , cast(null as array<string>)                                           as platform_tags
        , cast(null as string)                                                  as platform_parent_name
        , cast(null as string)                                                  as platform_object_code
        , min(ps.first_date)                                                    as platform_first_date
        , max(ps.last_date)                                                     as platform_last_date
        , false                                                                 as is_live_flow
        , 'fact_marketing_event'                                                as record_source_table
    from paid_spelling ps
    group by ps.platform, ps.platform_object_id

),

-- BigCommerce marketing promotions ---------------------------------------------------------------------------------

promotion_object as (

    select
          'BIGCOMMERCE'                                                         as platform
        , p.source_storefront_code                                              as platform_account
        , 'PROMOTION'                                                           as platform_object_type
        , p.source_promotion_id                                                 as platform_object_id
        , p.promotion_name                                                      as platform_object_name
        , cast(null as array<string>)                                           as platform_tags
        , cast(null as string)                                                  as platform_parent_name
        , p.promotion_code                                                      as platform_object_code
        , p.promotion_start_date                                                as platform_first_date
        , p.promotion_end_date                                                  as platform_last_date
        , false                                                                 as is_live_flow
        , 'dim_promotion'                                                       as record_source_table
    from {{ ref('dim_promotion') }} p
    where p.is_current_row = 1
      and p.source_system = 'BigCommerce'
      and p.promotion_class = 'MARKETING_PROMOTION'

),

platform_object as (

    select * from send_object
    union all
    select * from flow_object
    union all
    select * from sfdc_object
    union all
    select * from paid_object
    union all
    select * from promotion_object

),

object as (

    select
          {{ generate_surrogate_key(['o.platform', 'o.platform_account', 'o.platform_object_type', 'o.platform_object_id']) }} as campaign_platform_key
        , o.*
        , case
            when o.platform in ('KLAVIYO', 'SALESFORCE', 'BIGCOMMERCE') then o.platform
            else 'PAID'
          end                                                                   as match_platform
        , lower(trim(o.platform_object_name))                                   as name_normalized
        , lower(trim(o.platform_parent_name))                                   as parent_normalized
        , lower(trim(o.platform_object_code))                                   as code_normalized
    from platform_object o

),

object_tag as (

    select
          o.campaign_platform_key
        , o.match_platform
        , explode(transform(o.platform_tags, t -> lower(trim(t))))              as tag_normalized
    from object o
    where o.platform_tags is not null

),

-- Candidates, one row per matching alias --------------------------------------------------------------------------

candidate as (

    -- R0 OBJECT_ID (case-sensitive) and R1 NAME_EXACT
    select
          o.campaign_platform_key
        , a.rule_rank
        , a.link_method
        , a.campaign_id
        , a.campaign_key
        , a.match_value
        , 0                                                                     as match_length
    from object o
    inner join alias a
        on a.match_platform in (o.match_platform, 'ANY')
        and (
               (a.match_type = 'OBJECT_ID' and a.match_value_normalized = trim(o.platform_object_id))
            or (a.match_type = 'NAME_EXACT' and a.match_value_normalized = o.name_normalized)
        )

    union all

    -- R2 TAG and R6 PROGRAM_TAG
    select
          t.campaign_platform_key
        , a.rule_rank
        , a.link_method
        , a.campaign_id
        , a.campaign_key
        , a.match_value
        , 0                                                                     as match_length
    from object_tag t
    inner join alias a
        on a.match_platform in (t.match_platform, 'ANY')
        and a.match_type in ('TAG', 'PROGRAM_TAG')
        and a.match_value_normalized = t.tag_normalized

    union all

    -- R2a NAME_CONTAINS (Klaviyo sends), R3 UTM_PREFIX: longest match wins
    select
          o.campaign_platform_key
        , a.rule_rank
        , a.link_method
        , a.campaign_id
        , a.campaign_key
        , a.match_value
        , length(a.match_value_normalized)                                      as match_length
    from object o
    inner join alias a
        on a.match_platform in (o.match_platform, 'ANY')
        and (
               (a.match_type = 'NAME_CONTAINS' and o.platform_object_type = 'SEND'
                and contains(o.name_normalized, a.match_value_normalized))
            or (a.match_type = 'UTM_PREFIX' and o.platform_object_type = 'UTM_CAMPAIGN'
                and startswith(o.platform_object_id, a.match_value_normalized))
        )

    union all

    -- R4 CODE_EXACT and R5 PARENT_NAME
    select
          o.campaign_platform_key
        , a.rule_rank
        , a.link_method
        , a.campaign_id
        , a.campaign_key
        , a.match_value
        , 0                                                                     as match_length
    from object o
    inner join alias a
        on a.match_platform in (o.match_platform, 'ANY')
        and (
               (a.match_type = 'CODE_EXACT' and a.match_value_normalized = o.code_normalized)
            or (a.match_type = 'PARENT_NAME' and a.match_value_normalized = o.parent_normalized)
        )

),

winning_rule as (

    select
          c.campaign_platform_key
        , min(c.rule_rank)                                                      as winning_rank
    from candidate c
    group by c.campaign_platform_key

),

winning_length as (

    select
          c.campaign_platform_key
        , max(c.match_length)                                                   as winning_length
    from candidate c
    inner join winning_rule w
        on w.campaign_platform_key = c.campaign_platform_key
        and w.winning_rank = c.rule_rank
    group by c.campaign_platform_key

),

resolution as (

    select
          c.campaign_platform_key
        , count(distinct c.campaign_id)                                         as campaign_count
        , min(c.campaign_id)                                                    as campaign_id
        , min(c.campaign_key)                                                   as campaign_key
        , min(c.link_method)                                                    as link_method
        , concat_ws(' | ', array_sort(collect_set(c.match_value)))              as matched_alias_value
    from candidate c
    inner join winning_rule w
        on w.campaign_platform_key = c.campaign_platform_key
        and w.winning_rank = c.rule_rank
    inner join winning_length l
        on l.campaign_platform_key = c.campaign_platform_key
        and l.winning_length = c.match_length
    group by c.campaign_platform_key

),

final as (

    select
          o.campaign_platform_key
        , case when r.campaign_count = 1 then r.campaign_key else {{ unknown_member_key() }} end as campaign_key
        , case when r.campaign_count = 1 then r.campaign_id else 'UNCLASSIFIED' end              as campaign_id
        , o.platform
        , o.platform_account
        , o.platform_object_type
        , o.platform_object_id
        , o.platform_object_name
        , o.platform_tags
        , o.platform_parent_name
        , o.platform_first_date
        , o.platform_last_date
        , case
            when r.campaign_count = 1 then r.link_method
            when r.campaign_count > 1 then 'AMBIGUOUS'
            else 'UNRESOLVED'
          end                                                                   as link_method
        , r.matched_alias_value
        -- a live flow is current activity whatever its last edit date; an open-ended object (no last date) is too
        , case
            when o.is_live_flow then false
            else coalesce(o.platform_last_date, current_date()) < date'{{ var("campaign_compliance_start_date") }}'
          end                                                                   as is_pre_register
        , o.record_source_table
        , {{ audit_columns() }}
    from object o
    left join resolution r
        on r.campaign_platform_key = o.campaign_platform_key

)

select * from final