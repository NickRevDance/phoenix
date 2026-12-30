{{ config(
    materialized = 'incremental',
    unique_key = ['snapshot_date', 'audience_key'],
    incremental_strategy = 'merge',
    on_schema_change = 'sync_all_columns',
    full_refresh = false
) }}

-- Klaviyo membership tables only hold current members, so growth history exists only in these daily
-- snapshots; full_refresh = false keeps a rebuild from wiping it.
-- EDW-223 (O1): first capture wins. A day that already has rows is not written again, so the midday job cannot move
-- a closed day. To retake a day on purpose:
--   dbt build -s fact_audience_size_daily --vars '{recapture_audience_snapshot: true}'
-- The nightly run lands just after midnight Central, so a snapshot is labelled with the day that just closed.

with

account as (

    select coalesce(max_by(ah.timezone, ah.observed_at), 'UTC') as account_timezone
    from {{ ref('silver_klaviyo_account_history') }} ah

),

snapshot as (

    select date_sub(cast(from_utc_timestamp(current_timestamp(), a.account_timezone) as date), 1) as snapshot_date
    from account a

),

audience as (

    select a.*
    from {{ ref('dim_audience') }} a
    where a.audience_key <> {{ unknown_member_key() }}
      and not a.is_source_deleted_flag

),

list_joins as (

    select
          lp.list_id
        , count(*)                                                              as members_joined
    from {{ ref('silver_klaviyo_list_person') }} lp
    cross join account a
    cross join snapshot s
    where cast(from_utc_timestamp(lp.joined_group_at, a.account_timezone) as date) = s.snapshot_date
    group by lp.list_id

),

{% if is_incremental() %}
prior_date as (

    select max(p.snapshot_date) as prior_snapshot_date
    from {{ this }} p
    cross join snapshot s
    where p.snapshot_date < s.snapshot_date

),

prior as (

    select
          t.audience_key
        , t.member_count
    from {{ this }} t
    inner join prior_date pd
        on t.snapshot_date = pd.prior_snapshot_date

),
{% endif %}

final as (

    select
          s.snapshot_date
        , cast(date_format(s.snapshot_date, 'yyyyMMdd') as int)                 as snapshot_date_key
        , a.audience_key
        , 'Klaviyo'                                                             as source_system
        , a.audience_type
        , a.audience_id
        , a.audience_name
        , a.current_member_count                                                as member_count
        {% if is_incremental() %}
        , p.member_count                                                        as prior_member_count
        , a.current_member_count - p.member_count                               as net_member_change
        {% else %}
        , cast(null as bigint)                                                  as prior_member_count
        , cast(null as bigint)                                                  as net_member_change
        {% endif %}
        , case when a.audience_type = 'list' then coalesce(j.members_joined, 0) end as members_added
        {% if is_incremental() %}
        , case
            when a.audience_type = 'list' and p.member_count is not null
            then p.member_count + coalesce(j.members_joined, 0) - a.current_member_count
          end                                                                   as members_removed
        {% else %}
        , cast(null as bigint)                                                  as members_removed
        {% endif %}
        , {{ audit_columns() }}
    from audience a
    cross join snapshot s
    left join list_joins j
        on a.audience_type = 'list'
        and j.list_id = a.audience_id
    {% if is_incremental() %}
    left join prior p
        on p.audience_key = a.audience_key
    {% endif %}

)

select f.*
from final f
{% if is_incremental() and not var('recapture_audience_snapshot', false) %}
where not exists (
        select 1
        from {{ this }} t
        where t.snapshot_date = f.snapshot_date
      )
{% endif %}