{{ config(materialized = 'table') }}

-- Campaign x platform account x marketing channel x event date (EDW-113), rebuilt nightly. Engagement counts
-- reportable marketing messages only: not excluded from reporting, at least one delivery, purpose MARKETING.
-- new_*_campaign counts a profile once, on the channel and date of its first touch in the campaign, so it adds up to
-- campaign reach; new_*_channel does the same inside one channel. A dated campaign's first touch covers its whole
-- life; always-on programs and the reserved members restart each fiscal year (unique_scope).
-- Event registrations sit on the EVENT channel.

with

campaign as (

    select
          c.campaign_key
        , c.business_line                                                       as campaign_business_line
        , c.initiative_code
        , c.start_date
        , c.end_date
        , case
            when not c.is_always_on and c.fiscal_year is not null then 'CAMPAIGN_LIFE'
            else 'FISCAL_YEAR'
          end                                                                   as unique_scope
    from {{ ref('dim_campaign') }} c
    where c.is_current_row = 1

),

dim_date as (

    select
          d.date_key
        , d.fiscal_year
    from {{ ref('dim_date') }} d

),

channel as (

    select
          ch.marketing_channel_key
        , ch.marketing_channel_code
    from {{ ref('dim_marketing_channel') }} ch

),

message_day as (

    select p.*
    from {{ ref('fact_message_performance_daily') }} p

),

delivered_message as (

    select p.marketing_message_key
    from message_day p
    group by p.marketing_message_key
    having sum(p.delivered) > 0

),

reportable_message as (

    select
          m.marketing_message_key
        , m.campaign_key
        , coalesce(ch.marketing_channel_key, {{ unknown_member_key() }})        as marketing_channel_key
    from {{ ref('dim_marketing_message') }} m
    inner join delivered_message dm
        on dm.marketing_message_key = m.marketing_message_key
    left join channel ch
        on ch.marketing_channel_code = upper(m.send_channel)
    where m.message_purpose = 'MARKETING'
      and not m.exclude_from_reporting

),

service_message as (

    select m.marketing_message_key
    from {{ ref('dim_marketing_message') }} m
    where m.message_purpose in ('ADMIN', 'TRANSACTIONAL')
      and not m.exclude_from_reporting

),

-- Counts ----------------------------------------------------------------------------------------------------------

engagement as (

    select
          p.campaign_key
        , p.platform_account
        , p.marketing_channel_key
        , p.event_date
        , p.event_date_key
        , count(distinct p.marketing_message_key)                               as message_count
        , sum(p.recipients)                                                     as recipients
        , sum(p.delivered)                                                      as delivered
        , sum(p.bounces)                                                        as bounces
        , sum(p.opens)                                                          as opens
        , sum(p.human_opens)                                                    as human_opens
        , sum(p.clicks)                                                         as clicks
        , sum(p.human_clicks)                                                   as human_clicks
        , sum(p.unsubscribes)                                                   as unsubscribes
        , sum(p.spam_complaints)                                                as spam_complaints
    from message_day p
    inner join reportable_message rm
        on rm.marketing_message_key = p.marketing_message_key
    where p.recipients + p.delivered + p.opens + p.clicks + p.unsubscribes + p.spam_complaints > 0
    group by p.campaign_key, p.platform_account, p.marketing_channel_key, p.event_date, p.event_date_key

),

service_volume as (

    select
          p.campaign_key
        , p.platform_account
        , p.marketing_channel_key
        , p.event_date
        , p.event_date_key
        , sum(p.recipients)                                                     as admin_transactional_recipients
        , sum(p.delivered)                                                      as admin_transactional_delivered
    from message_day p
    inner join service_message sm
        on sm.marketing_message_key = p.marketing_message_key
    where p.recipients + p.delivered > 0
    group by p.campaign_key, p.platform_account, p.marketing_channel_key, p.event_date, p.event_date_key

),

-- New reach -------------------------------------------------------------------------------------------------------

person_day as (

    select
          rm.campaign_key
        , e.platform_account
        , rm.marketing_channel_key
        , e.event_date
        , e.event_date_key
        , case when c.unique_scope = 'FISCAL_YEAR' then d.fiscal_year else 0 end as scope_period
        , e.profile_id
        , min(case when (e.message_channel = 'sms' and e.message_event_type = 'relayed')
               or (coalesce(e.message_channel, '') <> 'sms' and e.message_event_type in ('received', 'bounced')) then e.event_datetime_utc end) as recipient_at
        , min(case when e.message_event_type = 'opened' then e.event_datetime_utc end) as open_at
        , min(case when e.message_event_type = 'opened' and not e.is_machine_open then e.event_datetime_utc end) as human_open_at
        , min(case when e.message_event_type = 'clicked' then e.event_datetime_utc end) as click_at
        , min(case when e.message_event_type = 'clicked' and not e.is_bot_click and not e.is_machine_open then e.event_datetime_utc end) as human_click_at
    from {{ ref('fact_marketing_event') }} e
    inner join reportable_message rm
        on rm.marketing_message_key = e.marketing_message_key
    inner join campaign c
        on c.campaign_key = rm.campaign_key
    left join dim_date d
        on d.date_key = e.event_date_key
    where e.profile_id is not null
      and e.message_event_type in ('received', 'bounced', 'relayed', 'opened', 'clicked')
    group by rm.campaign_key, e.platform_account, rm.marketing_channel_key, e.event_date, e.event_date_key
           , case when c.unique_scope = 'FISCAL_YEAR' then d.fiscal_year else 0 end, e.profile_id

),

first_touch as (

    select
          pd.*
        {%- for m in ['recipient', 'open', 'human_open', 'click', 'human_click'] %}
        , min(case when pd.{{ m }}_at is not null then struct(pd.{{ m }}_at, pd.marketing_channel_key) end) over in_campaign as {{ m }}_first_campaign
        , min(pd.{{ m }}_at) over in_channel                                    as {{ m }}_first_channel
        {%- endfor %}
    from person_day pd
    window in_campaign as (partition by pd.campaign_key, pd.platform_account, pd.scope_period, pd.profile_id)
         , in_channel as (partition by pd.campaign_key, pd.platform_account, pd.scope_period, pd.profile_id, pd.marketing_channel_key)

),

new_reach as (

    select
          f.campaign_key
        , f.platform_account
        , f.marketing_channel_key
        , f.event_date
        , f.event_date_key
        {%- for m, name in [('recipient', 'recipients'), ('open', 'openers'), ('human_open', 'human_openers'), ('click', 'clickers'), ('human_click', 'human_clickers')] %}
        , count_if(struct(f.{{ m }}_at, f.marketing_channel_key) = f.{{ m }}_first_campaign) as new_{{ name }}_campaign
        , count_if(f.{{ m }}_at = f.{{ m }}_first_channel)                      as new_{{ name }}_channel
        {%- endfor %}
    from first_touch f
    group by f.campaign_key, f.platform_account, f.marketing_channel_key, f.event_date, f.event_date_key

),

-- Event registrations ---------------------------------------------------------------------------------------------

registration_event as (

    select
          e.event_id
        , e.platform_account
        , e.profile_id
        , e.event_date
        , e.event_date_key
        , e.event_datetime_utc
        , e.metric_name = 'Registered as Vendor for Energize'                   as is_vendor
    from {{ ref('fact_marketing_event') }} e
    inner join {{ ref('dim_marketing_event_type') }} t
        on t.marketing_event_type_key = e.marketing_event_type_key
    where t.event_category = 'EVENT_REGISTRATION'

),

-- the Energize campaign whose register window holds the date, else the next one
registration as (

    select *
    from (
        select
              r.*
            , coalesce(c.campaign_key, {{ unknown_member_key() }})              as campaign_key
            , row_number() over (partition by r.event_id order by c.start_date, c.campaign_key) as campaign_rank
        from registration_event r
        left join campaign c
            on c.initiative_code = 'ENERGIZE'
            and r.event_date <= coalesce(c.end_date, date'9999-12-31')
    )
    where campaign_rank = 1

),

registration_ranked as (

    select
          r.*
        , row_number() over (
            partition by r.campaign_key, r.platform_account, r.profile_id, r.is_vendor
            order by r.event_datetime_utc, r.event_id)                          as profile_rank
    from registration r

),

registrations as (

    select
          r.campaign_key
        , r.platform_account
        , ch.marketing_channel_key
        , r.event_date
        , r.event_date_key
        , count_if(not r.is_vendor)                                             as registrations
        , count_if(not r.is_vendor and r.profile_rank = 1 and r.profile_id is not null) as new_registrants_campaign
        , count_if(r.is_vendor)                                                 as vendor_registrations
    from registration_ranked r
    inner join channel ch
        on ch.marketing_channel_code = 'EVENT'
    group by r.campaign_key, r.platform_account, ch.marketing_channel_key, r.event_date, r.event_date_key

),

grain as (

    select campaign_key, platform_account, marketing_channel_key, event_date, event_date_key from engagement
    union
    select campaign_key, platform_account, marketing_channel_key, event_date, event_date_key from service_volume
    union
    select campaign_key, platform_account, marketing_channel_key, event_date, event_date_key from registrations

),

final as (

    select
          {{ generate_surrogate_key(['g.campaign_key', 'g.platform_account', 'g.marketing_channel_key', 'g.event_date']) }} as campaign_channel_daily_key
        , g.platform_account
        , case when g.platform_account = '2D4' then 'DTC' else 'B2B' end        as business_line
        , c.campaign_business_line
        , g.campaign_key
        , g.marketing_channel_key
        , g.event_date_key
        , g.event_date
        , c.unique_scope
        , cast(coalesce(e.message_count, 0) as int)                             as message_count
        {%- for m in ['recipients', 'delivered', 'bounces', 'opens', 'human_opens', 'clicks', 'human_clicks', 'unsubscribes', 'spam_complaints'] %}
        , coalesce(e.{{ m }}, 0)                                                as {{ m }}
        {%- endfor %}
        {%- for scope in ['campaign', 'channel'] %}
        {%- for m in ['recipients', 'openers', 'human_openers', 'clickers', 'human_clickers'] %}
        , coalesce(n.new_{{ m }}_{{ scope }}, 0)                                as new_{{ m }}_{{ scope }}
        {%- endfor %}
        {%- endfor %}
        , coalesce(s.admin_transactional_recipients, 0)                         as admin_transactional_recipients
        , coalesce(s.admin_transactional_delivered, 0)                          as admin_transactional_delivered
        , coalesce(r.registrations, 0)                                          as registrations
        , coalesce(r.new_registrants_campaign, 0)                               as new_registrants_campaign
        , coalesce(r.vendor_registrations, 0)                                   as vendor_registrations
        , cast(null as decimal(38,6))                                           as spend_amount_usd  -- no spend source yet
        , 'fact_marketing_event'                                                as record_source_table
        , {{ audit_columns() }}
    from grain g
    inner join campaign c
        on c.campaign_key = g.campaign_key
    {%- for a, t in [('e', 'engagement'), ('n', 'new_reach'), ('s', 'service_volume'), ('r', 'registrations')] %}
    left join {{ t }} {{ a }}
        on {{ a }}.campaign_key = g.campaign_key
        and {{ a }}.platform_account = g.platform_account
        and {{ a }}.marketing_channel_key = g.marketing_channel_key
        and {{ a }}.event_date = g.event_date
    {%- endfor %}

)

select * from final
