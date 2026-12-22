{{ config(severity = 'warn') }}

-- Over 5 percent of a property's sessions in a week read the UNKNOWN channel. Moves to 3 percent once website / lockup
-- has a channel rule.

select
      s.platform_account
    , date_trunc('week', s.session_date)        as week_start
    , count(*)                                  as sessions
    , count_if(s.marketing_channel_key = {{ unknown_member_key() }}) as unknown_sessions
from {{ ref('fact_digital_session') }} s
inner join {{ ref('dim_digital_property') }} p
    on p.digital_property_key = s.digital_property_key
where s.session_date >= p.reporting_start_date
group by s.platform_account, date_trunc('week', s.session_date)
having count_if(s.marketing_channel_key = {{ unknown_member_key() }}) > 0.05 * count(*)
