{{ config(materialized = 'table') }}

-- One row per flow per day from silver_snapshot_dim_marketing_flow history (via dim_marketing_flow versions):
-- the version in effect on each day in the account timezone. History starts the day the snapshot first ran;
-- a change is dated by the run that captured it (nightly Prod Daily lands just after midnight Central).

with

account as (

    select coalesce(max_by(ah.timezone, ah.observed_at), 'UTC') as account_timezone
    from {{ ref('silver_klaviyo_account_history') }} ah

),

today as (

    select cast(from_utc_timestamp(current_timestamp(), a.account_timezone) as date) as today_local
    from account a

),

flow_version as (

    select
          f.marketing_flow_key
        , f.source_system
        , f.flow_id
        , f.flow_name
        , f.flow_status
        , f.is_archived
        , f.trigger_type
        , f.version_number
        , cast(from_utc_timestamp(f.effective_start_datetime, a.account_timezone) as date) as valid_from_date
        , cast(from_utc_timestamp(f.effective_end_datetime, a.account_timezone) as date)   as valid_to_date
    from {{ ref('dim_marketing_flow') }} f
    cross join account a
    where f.marketing_flow_key <> {{ unknown_member_key() }}

),

daily as (

    select
          d.date                                                                as snapshot_date
        , d.date_key                                                            as snapshot_date_key
        , v.*
    from flow_version v
    cross join today t
    inner join {{ ref('dim_date') }} d
        on d.date >= v.valid_from_date
        and d.date < coalesce(v.valid_to_date, date_add(t.today_local, 1))
        and d.date <= t.today_local

),

final as (

    select
          dl.snapshot_date
        , dl.snapshot_date_key
        , dl.marketing_flow_key
        , dl.source_system
        , dl.flow_id
        , dl.flow_name
        , dl.flow_status
        , dl.is_archived
        , dl.trigger_type
        , dl.flow_status = 'live' and not coalesce(dl.is_archived, false)       as is_live
        , lag(dl.flow_status) over w                                            as prior_flow_status
        , coalesce(lag(dl.flow_status) over w <> dl.flow_status, false)         as is_status_changed
        , {{ audit_columns() }}
    from daily dl
    window w as (partition by dl.marketing_flow_key order by dl.snapshot_date)

)

select * from final
