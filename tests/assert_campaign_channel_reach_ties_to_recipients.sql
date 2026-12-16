{{ config(severity = 'warn') }}

-- EDW-113: new_recipients_campaign summed over a campaign's scope equals its distinct recipients, per account. Events
-- synced after the table was built are left out, since the event fact also refreshes between builds.

with built as (

    select max(f.etl_update_datetime) as built_at
    from {{ ref('fact_campaign_channel_daily') }} f

),

scorecard as (

    select
          f.campaign_key
        , f.platform_account
        , case when f.unique_scope = 'FISCAL_YEAR' then d.fiscal_year else 0 end as scope_period
        , sum(f.new_recipients_campaign)                                        as reach
        , sum(f.recipients)                                                     as recipients
    from {{ ref('fact_campaign_channel_daily') }} f
    inner join {{ ref('dim_date') }} d
        on d.date_key = f.event_date_key
    group by f.campaign_key, f.platform_account, case when f.unique_scope = 'FISCAL_YEAR' then d.fiscal_year else 0 end

),

delivered_message as (

    select e.marketing_message_key
    from {{ ref('fact_marketing_event') }} e
    cross join built b
    where e.message_event_type = 'received'
      and e.source_synced_datetime <= b.built_at
    group by e.marketing_message_key

),

event as (

    select
          m.campaign_key
        , e.platform_account
        , case when c.is_always_on or c.fiscal_year is null then d.fiscal_year else 0 end as scope_period
        , count(distinct e.profile_id)                                          as reach
        , count(*)                                                              as recipients
    from {{ ref('fact_marketing_event') }} e
    cross join built b
    inner join delivered_message dm
        on dm.marketing_message_key = e.marketing_message_key
    inner join {{ ref('dim_marketing_message') }} m
        on m.marketing_message_key = e.marketing_message_key
    inner join {{ ref('dim_campaign') }} c
        on c.campaign_key = m.campaign_key
        and c.is_current_row = 1
    inner join {{ ref('dim_date') }} d
        on d.date_key = e.event_date_key
    where m.message_purpose = 'MARKETING'
      and not m.exclude_from_reporting
      and e.source_synced_datetime <= b.built_at
      and ((e.message_channel = 'sms' and e.message_event_type = 'relayed')
        or (coalesce(e.message_channel, '') <> 'sms' and e.message_event_type in ('received', 'bounced')))
    group by m.campaign_key, e.platform_account
           , case when c.is_always_on or c.fiscal_year is null then d.fiscal_year else 0 end

)

select
      coalesce(s.campaign_key, e.campaign_key)                                  as campaign_key
    , coalesce(s.platform_account, e.platform_account)                          as platform_account
    , coalesce(s.scope_period, e.scope_period)                                  as scope_period
    , s.reach                                                                   as scorecard_reach
    , e.reach                                                                   as event_reach
from scorecard s
full outer join event e
    on e.campaign_key = s.campaign_key
    and e.platform_account = s.platform_account
    and e.scope_period = s.scope_period
where coalesce(s.reach, 0) <> coalesce(e.reach, 0)
   or coalesce(s.recipients, 0) <> coalesce(e.recipients, 0)
