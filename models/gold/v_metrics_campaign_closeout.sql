{{ config(materialized = 'view') }}

-- V_METRICS_CAMPAIGN_CLOSEOUT (EDW-113). One row per governed campaign across accounts; always-on programs are left
-- out. Engagement counts events from start_date to reporting_end_date. Attribution counts orders to
-- attribution_close_date, the reporting end plus the attribution window in force on it, and the campaign reads CLOSED
-- once that date has passed. A closed campaign's figures still move as invoices post and returns arrive.
-- What gold has no source for is a typed NULL with a status column beside it.
{%- set engagement_columns = ['recipients', 'delivered', 'new_recipients_campaign', 'new_human_openers_campaign', 'new_human_clickers_campaign', 'unsubscribes'] %}
{%- set registration_columns = ['registrations', 'new_registrants_campaign', 'vendor_registrations'] %}
{%- set count_columns = ['headline_orders', 'headline_orders_high', 'headline_orders_medium', 'headline_orders_low', 'klaviyo_claimed_orders'] %}
{%- set value_columns = [
      'invoiced_net_sales_usd', 'invoiced_net_sales_usd_high', 'invoiced_net_sales_usd_medium', 'invoiced_net_sales_usd_low'
    , 'linked_return_value_usd', 'linked_return_value_usd_high', 'linked_return_value_usd_medium', 'linked_return_value_usd_low'
    , 'klaviyo_claimed_value_usd', 'klaviyo_claimed_value_as_reported'
] %}

with

scorecard as (

    select s.*
    from {{ ref('v_metrics_campaign_scorecard') }} s

),

freshness as (

    select
          max(s.data_through_datetime)                                          as data_through_datetime
        , cast(from_utc_timestamp(max(s.data_through_datetime), 'America/Chicago') as date) as as_of_date
    from scorecard s

),

window_setting as (

    select
          s.effective_from_date
        , s.effective_to_date
        , max(cast(s.setting_value as int))                                     as window_days
    from {{ ref('ref_attribution_setting') }} s
    where s.setting_name = 'ATTRIBUTION_WINDOW_DAYS'
    group by s.effective_from_date, s.effective_to_date

),

campaign_window as (

    select
          c.campaign_key
        , max(ws.window_days)                                                   as attribution_window_days
    from {{ ref('v_dim_campaign_current') }} c
    inner join window_setting ws
        on c.reporting_end_date >= ws.effective_from_date
        and c.reporting_end_date < ws.effective_to_date
    group by c.campaign_key

),

-- the registration metrics start partway through the history, so an event that ended before them has no source
registration_source as (

    select min(s.activity_date)                                                 as first_registration_date
    from scorecard s
    where s.registrations + s.vendor_registrations > 0

),

campaign as (

    select
          c.*
        , w.attribution_window_days
        , date_add(c.reporting_end_date, w.attribution_window_days)             as attribution_close_date
        , case
            when c.campaign_type <> 'EVENT' then 'NOT_APPLICABLE'
            when c.initiative_code = 'ENERGIZE' and c.reporting_end_date >= rs.first_registration_date then 'AVAILABLE'
            else 'NOT_AVAILABLE'
          end                                                                   as registrations_status
    from {{ ref('v_dim_campaign_current') }} c
    cross join registration_source rs
    left join campaign_window w
        on w.campaign_key = c.campaign_key
    where not c.is_always_on
      and c.campaign_key not in ({{ unknown_member_key() }}, {{ default_member_key() }})

),

measures as (

    select
          c.campaign_key
        , array_join(array_sort(collect_set(case when s.recipients > 0 and s.activity_date <= c.reporting_end_date then s.platform_account end)), ', ') as platform_accounts
        {%- for m in engagement_columns %}
        , sum(case when s.activity_date <= c.reporting_end_date then s.{{ m }} end) as {{ m }}
        {%- endfor %}
        {%- for m in count_columns + value_columns %}
        , sum(s.{{ m }})                                                        as {{ m }}
        {%- endfor %}
    from campaign c
    inner join scorecard s
        on s.campaign_key = c.campaign_key
        and s.activity_date >= c.start_date
        and s.activity_date <= c.attribution_close_date
    group by c.campaign_key

),

-- the scorecard has already put each registration on its campaign, an early one included
registration_summary as (

    select
          s.campaign_key
        {%- for m in registration_columns %}
        , sum(s.{{ m }})                                                        as {{ m }}
        {%- endfor %}
    from scorecard s
    group by s.campaign_key

),

delivered_message as (

    select p.marketing_message_key
    from {{ ref('fact_message_performance_daily') }} p
    group by p.marketing_message_key
    having sum(p.delivered) > 0

),

-- reportable marketing sends, as the scorecard counts them
send as (

    select
          m.marketing_message_key
        , m.campaign_key
        , m.is_ab_test
    from {{ ref('dim_marketing_message') }} m
    inner join delivered_message dm
        on dm.marketing_message_key = m.marketing_message_key
    where m.message_type = 'SEND'
      and m.message_purpose = 'MARKETING'
      and not m.exclude_from_reporting

),

send_summary as (

    select
          s.campaign_key
        , count_if(s.is_ab_test)                                                as ab_test_send_count
    from send s
    group by s.campaign_key

),

audience_summary as (

    select
          s.campaign_key
        , array_join(array_sort(collect_set(a.audience_name)), '; ')            as audiences_sent_to
    from send s
    inner join {{ ref('bridge_campaign_audience') }} b
        on b.marketing_message_key = s.marketing_message_key
        and b.inclusion_type = 'included'
    inner join {{ ref('dim_audience') }} a
        on a.audience_key = b.audience_key
    group by s.campaign_key

)

select
      c.campaign_key
    , c.campaign_id
    , c.campaign_name
    , c.campaign_type
    , c.initiative_code
    , c.fiscal_year                                                             as campaign_fiscal_year
    , c.business_line                                                           as campaign_business_line
    , c.objective
    , c.audience
    , au.audiences_sent_to
    , nullif(m.platform_accounts, '')                                           as platform_accounts

    -- Window
    , c.start_date
    , c.end_date
    , c.reporting_end_date
    , c.attribution_window_days
    , c.attribution_close_date
    , f.as_of_date
    , case when coalesce(f.as_of_date > c.attribution_close_date, false) then 'CLOSED' else 'IN_FLIGHT' end as closeout_status

    -- Reach and engagement
    {%- for m in engagement_columns %}
    , coalesce(m.{{ m }}, 0)                                                    as {{ m }}
    {%- endfor %}
    , coalesce(ss.ab_test_send_count, 0)                                        as ab_test_send_count

    -- Headline: invoiced_net_sales_usd + linked_return_value_usd. Klaviyo's claim beside it
    {%- for m in count_columns %}
    , coalesce(m.{{ m }}, 0)                                                    as {{ m }}
    {%- endfor %}
    {%- for m in value_columns %}
    , {{ amount('coalesce(m.' ~ m ~ ', 0)') }}                                  as {{ m }}
    {%- endfor %}

    -- Event outcomes: only Energize has a registration source, from December 2025
    {%- for m in registration_columns %}
    , case when c.registrations_status = 'AVAILABLE' then coalesce(r.{{ m }}, 0) end as {{ m }}
    {%- endfor %}
    , c.registrations_status
    , cast(null as bigint)                                                      as attendance_count
    , case when c.campaign_type = 'EVENT' then 'NOT_AVAILABLE' else 'NOT_APPLICABLE' end as attendance_status

    -- No source yet
    , cast(null as decimal(38,6))                                               as spend_amount_usd
    , 'NOT_AVAILABLE'                                                           as spend_status
    , cast(null as decimal(38,6))                                               as incremental_net_sales_usd
    , 'NOT_AVAILABLE'                                                           as incremental_evidence_status

    , f.data_through_datetime
from campaign c
cross join freshness f
left join measures m
    on m.campaign_key = c.campaign_key
left join registration_summary r
    on r.campaign_key = c.campaign_key
left join send_summary ss
    on ss.campaign_key = c.campaign_key
left join audience_summary au
    on au.campaign_key = c.campaign_key
