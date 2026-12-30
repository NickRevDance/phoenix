{{ config(severity = 'warn') }}

-- EDW-113: new_recipients_campaign summed over a campaign's scope equals its distinct recipients, per account.
-- EDW-223 (D53): the table is built at the nightly only and the event fact is also loaded at midday, so the test
-- asserts only while the table is newer than the event fact's last load. Otherwise it returns no rows. The earlier
-- sync-time guard is out: a midday load re-stamps events the nightly counted, so it could not make the sides equal.

with gate as (

    select
          (select max(f.etl_update_datetime) from {{ ref('fact_campaign_channel_daily') }} f)
        > (select max(e.etl_update_datetime) from {{ ref('fact_marketing_event') }} e) as is_open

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
    where e.message_event_type = 'received'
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
cross join gate g
where g.is_open
  and (coalesce(s.reach, 0) <> coalesce(e.reach, 0)
    or coalesce(s.recipients, 0) <> coalesce(e.recipients, 0))