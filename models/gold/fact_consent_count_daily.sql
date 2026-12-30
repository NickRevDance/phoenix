{{ config(
    materialized = 'incremental',
    unique_key = 'consent_count_daily_key',
    incremental_strategy = 'merge',
    on_schema_change = 'sync_all_columns',
    merge_exclude_columns = ['etl_insert_datetime'],
    full_refresh = false
) }}

-- Profiles by channel, consent status and country group per day (EDW-113). Klaviyo holds current consent only, so
-- history exists only in these snapshots; full_refresh = false keeps a rebuild from wiping it. Like
-- fact_audience_size_daily, a snapshot is labelled with the Central day that just closed.
-- EDW-223 (D49): first capture wins. A day that already has rows is not written again, so a later build the same day
-- cannot move it. To retake a day on purpose:
--   dbt build -s fact_consent_count_daily --vars '{recapture_consent_snapshot: true}'
-- D51: subscribed_profile_count and subscribed_by_import_profile_count carry Klaviyo's consent value and method on
-- every row. Days taken before the columns read NULL until they are filled.
-- Every combination gets a row, zeros included.

with

snapshot as (

    select date_sub(cast(from_utc_timestamp(current_timestamp(), 'America/Chicago') as date), 1) as snapshot_date

),

profile as (

    select
          p.platform_account
        , p.customer_key
        , p.email_hash
        , nullif(trim(s.phone_number), '')                                      as phone_number
        , coalesce(p.is_email_marketable, false)                                as is_email_marketable
        , coalesce(p.is_sms_marketable, false)                                  as is_sms_marketable
        , coalesce(upper(p.email_marketing_consent) = 'SUBSCRIBED', false)      as is_email_subscribed
        , coalesce(upper(p.email_marketing_consent) = 'SUBSCRIBED'
               and upper(p.email_marketing_consent_method) = 'LIST_IMPORT', false) as is_email_subscribed_by_import
        , coalesce(upper(p.sms_marketing_consent) = 'SUBSCRIBED', false)        as is_sms_subscribed
        , coalesce(upper(p.sms_marketing_consent) = 'SUBSCRIBED'
               and upper(p.sms_marketing_consent_method) = 'LIST_IMPORT', false) as is_sms_subscribed_by_import
        -- only read when the profile is not marketable: one that subscribed and still can't be reached is suppressed
        , coalesce(p.is_suppressed, false) or coalesce(upper(p.email_marketing_consent) in ('UNSUBSCRIBED', 'SUBSCRIBED'), false) as is_email_suppressed
        , coalesce(upper(p.sms_marketing_consent) in ('UNSUBSCRIBED', 'SUBSCRIBED'), false) as is_sms_suppressed
        -- US territories count as US
        , case
            when upper(trim(p.country)) in ('US', 'USA', 'UNITED STATES', 'UNITED STATES OF AMERICA'
                , 'PUERTO RICO', 'PR', 'PRI', 'GUAM', 'GU', 'GUM'
                , 'U.S. VIRGIN ISLANDS', 'US VIRGIN ISLANDS', 'UNITED STATES VIRGIN ISLANDS', 'VIRGIN ISLANDS, U.S.', 'VI', 'VIR'
                , 'AMERICAN SAMOA', 'AS', 'ASM', 'NORTHERN MARIANA ISLANDS', 'MP', 'MNP') then 'US'
            when upper(trim(p.country)) in ('CA', 'CAN', 'CAD', 'CANADA') then 'CA'
            else 'OTHER'
          end                                                                   as country_group
    from {{ ref('dim_marketing_profile') }} p
    inner join {{ ref('silver_klaviyo_person') }} s
        on s.id = p.profile_id

),

-- a profile counts on a channel it has an address for
channel_profile as (

    select
          p.platform_account
        , 'EMAIL'                                                               as marketing_channel_code
        , case when p.is_email_marketable then 'MARKETABLE'
               when p.is_email_suppressed then 'SUPPRESSED'
               else 'NOT_SUBSCRIBED' end                                        as consent_status
        , p.country_group
        , p.customer_key
        , p.is_email_subscribed                                                 as is_subscribed
        , p.is_email_subscribed_by_import                                       as is_subscribed_by_import
    from profile p
    where p.email_hash is not null

    union all

    select
          p.platform_account
        , 'SMS'
        , case when p.is_sms_marketable then 'MARKETABLE'
               when p.is_sms_suppressed then 'SUPPRESSED'
               else 'NOT_SUBSCRIBED' end
        , p.country_group
        , p.customer_key
        , p.is_sms_subscribed
        , p.is_sms_subscribed_by_import
    from profile p
    where p.phone_number is not null

),

counts as (

    select
          cp.platform_account
        , cp.marketing_channel_code
        , cp.consent_status
        , cp.country_group
        , count(*)                                                              as profile_count
        , count_if(cp.customer_key <> {{ unknown_member_key() }})               as resolved_customer_profile_count
        , count_if(cp.is_subscribed)                                            as subscribed_profile_count
        , count_if(cp.is_subscribed_by_import)                                  as subscribed_by_import_profile_count
    from channel_profile cp
    group by cp.platform_account, cp.marketing_channel_code, cp.consent_status, cp.country_group

),

grid as (

    select
          a.platform_account
        , ch.marketing_channel_code
        , ch.marketing_channel_key
        , st.consent_status
        , cg.country_group
    from (select distinct p.platform_account from profile p) a
    cross join {{ ref('dim_marketing_channel') }} ch
    cross join (select explode(array('MARKETABLE', 'SUPPRESSED', 'NOT_SUBSCRIBED')) as consent_status) st
    cross join (select explode(array('US', 'CA', 'OTHER')) as country_group) cg
    where ch.marketing_channel_code in ('EMAIL', 'SMS')

),

final as (

    select
          {{ generate_surrogate_key(['g.platform_account', 'g.marketing_channel_key', 'g.consent_status', 'g.country_group', 's.snapshot_date']) }} as consent_count_daily_key
        , 'Klaviyo'                                                             as source_system
        , g.platform_account
        , g.marketing_channel_key
        , g.consent_status
        , g.country_group
        , s.snapshot_date
        , cast(date_format(s.snapshot_date, 'yyyyMMdd') as int)                 as snapshot_date_key
        , coalesce(c.profile_count, 0)                                          as profile_count
        , coalesce(c.resolved_customer_profile_count, 0)                        as resolved_customer_profile_count
        , coalesce(c.subscribed_profile_count, 0)                               as subscribed_profile_count
        , coalesce(c.subscribed_by_import_profile_count, 0)                     as subscribed_by_import_profile_count
        , 'dim_marketing_profile'                                               as record_source_table
        , {{ audit_columns() }}
    from grid g
    cross join snapshot s
    left join counts c
        on c.platform_account = g.platform_account
        and c.marketing_channel_code = g.marketing_channel_code
        and c.consent_status = g.consent_status
        and c.country_group = g.country_group

)

select f.*
from final f
{% if is_incremental() and not var('recapture_consent_snapshot', false) %}
where not exists (
        select 1
        from {{ this }} t
        where t.snapshot_date = f.snapshot_date
      )
{% endif %}