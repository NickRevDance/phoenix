{{ config(materialized = 'table') }}

{% set match_rule_version = '1.0' %}

with identity as (

    select i.* from {{ ref('silver_stage_customer_identity_source') }} i

),

d365_account as (

    select
          i.source_identity_id as account_id
        , i.source_email_hash
    from identity i
    where i.source_system = 'D365'

),

excluded_domain as (

    select distinct lower(trim(e.email_domain)) as email_domain
    from {{ ref('identity_email_exclusion') }} e
    where cast(e.is_active as int) = 1

),

shared_email as (

    -- An email on five or more D365 accounts is a shared mailbox, not an identity.
    select d.source_email_hash
    from d365_account d
    where d.source_email_hash is not null
    group by d.source_email_hash
    having count(*) >= 5

),

identity_flagged as (

    select
          i.*
        , case
            when i.source_email_hash is null then 1
            when ed.email_domain is not null then 1
            when se.source_email_hash is not null then 1
            else 0
          end as is_excluded_email_flag
    from identity i
    left join excluded_domain ed
        on i.source_email_domain = ed.email_domain
    left join shared_email se
        on i.source_email_hash = se.source_email_hash

),

override_active as (

    select
          trim(o.source_system)        as source_system
        , trim(o.source_identity_type) as source_identity_type
        , trim(o.source_identity_id)   as source_identity_id
        , trim(o.master_customer_id)   as master_customer_id
    from {{ ref('customer_identity_override') }} o
    where cast(o.is_active as int) = 1
      and current_date() between cast(o.effective_start_date as date) and cast(o.effective_end_date as date)

),

d365_email_candidate as (

    select
          f.source_email_hash
        , count(distinct f.source_identity_id) as candidate_count
        , min(f.source_identity_id)            as candidate_account_id
    from identity_flagged f
    where f.source_system = 'D365'
      and f.is_excluded_email_flag = 0
    group by f.source_email_hash

),

sfdc_email_candidate as (

    select
          f.source_email_hash
        , count(distinct f.explicit_account_id) as candidate_count
        , min(f.explicit_account_id)            as candidate_account_id
    from identity_flagged f
    inner join d365_account d
        on f.explicit_account_id = d.account_id
    where f.source_system = 'Salesforce'
      and f.source_identity_type = 'Account'
      and f.is_excluded_email_flag = 0
    group by f.source_email_hash

),

candidates as (

    select
          f.*
        , case when d0.account_id is not null then o.master_customer_id end as m0_account_id
        , case when f.source_system = 'D365' then f.source_identity_id end as m1_account_id
        , case when f.source_system in ('Salesforce', 'Klaviyo') and d2.account_id is not null then f.explicit_account_id end as m2_account_id
        , case when f.source_system = 'BigCommerce' and d2.account_id is not null then f.explicit_account_id end as m3_account_id
        , case when f.source_system in ('BigCommerce', 'Klaviyo') and f.is_excluded_email_flag = 0 then m4.candidate_count end as m4_candidate_count
        , case when f.source_system in ('BigCommerce', 'Klaviyo') and f.is_excluded_email_flag = 0 and m4.candidate_count = 1 then m4.candidate_account_id end as m4_account_id
        , case
            when f.is_excluded_email_flag = 1 then null
            when f.source_system in ('BigCommerce', 'Klaviyo') then m5.candidate_count
            when f.source_identity_type = 'Contact' and f.has_parent_link_flag = 0 then m5.candidate_count
          end as m5_candidate_count
        , case
            when f.is_excluded_email_flag = 1 or m5.candidate_count <> 1 then null
            when f.source_system in ('BigCommerce', 'Klaviyo') then m5.candidate_account_id
            when f.source_identity_type = 'Contact' and f.has_parent_link_flag = 0 then m5.candidate_account_id
          end as m5_account_id
    from identity_flagged f
    left join override_active o
        on f.source_system = o.source_system
       and f.source_identity_type = o.source_identity_type
       and f.source_identity_id = o.source_identity_id
    left join d365_account d0
        on o.master_customer_id = d0.account_id
    left join d365_account d2
        on f.explicit_account_id = d2.account_id
    left join sfdc_email_candidate m4
        on f.source_email_hash = m4.source_email_hash
    left join d365_email_candidate m5
        on f.source_email_hash = m5.source_email_hash

),

resolved as (

    select
          c.*
        , case
            when c.m0_account_id is not null then 'MANUAL_OVERRIDE'
            when c.m1_account_id is not null then 'IDENTITY'
            when c.m2_account_id is not null then 'EXPLICIT_ID'
            when c.m3_account_id is not null then 'EXPLICIT_NOTE'
            when c.m4_account_id is not null then 'EMAIL_VIA_SALESFORCE'
            when c.m5_account_id is not null then 'EMAIL_EXACT'
            when c.m4_candidate_count > 1 or c.m5_candidate_count > 1 then 'EMAIL_AMBIGUOUS'
            else 'NONE'
          end as match_method
        , coalesce(c.m0_account_id, c.m1_account_id, c.m2_account_id, c.m3_account_id, c.m4_account_id, c.m5_account_id) as master_customer_id
    from candidates c

),

with_conflict as (

    -- Conflict: a lower-precedence rule found a different single account. An
    -- override is the resolution of a conflict, so M0 is never flagged. M4 and
    -- M5 only populate for BigCommerce and Klaviyo, so Salesforce M2 never conflicts.
    select
          r.*
        , case
            when r.match_method in ('EXPLICIT_NOTE', 'EXPLICIT_ID') and r.m4_account_id <> r.master_customer_id then r.m4_account_id
            when r.match_method in ('EXPLICIT_NOTE', 'EXPLICIT_ID') and r.m5_account_id <> r.master_customer_id then r.m5_account_id
            when r.match_method = 'EMAIL_VIA_SALESFORCE' and r.m5_account_id <> r.master_customer_id then r.m5_account_id
          end as conflict_account_id
    from resolved r

),

final as (

    select
          w.customer_identity_key
        , w.source_system
        , w.source_identity_type
        , w.source_identity_id
        , w.source_storefront_code
        , w.source_email_hash
        , w.source_email_domain
        , w.source_status
        , w.source_created_date
        , w.is_excluded_email_flag

        , w.master_customer_id
        , case
            when w.master_customer_id is not null then xxhash64(w.master_customer_id, 'D365')  -- same recipe as dim_customer.customer_key on the D365 row
            else cast({{ unknown_member_key() }} as bigint)
          end as customer_key
        , w.match_method
        , cast(case w.match_method
            when 'MANUAL_OVERRIDE'      then 1.00
            when 'IDENTITY'             then 1.00
            when 'EXPLICIT_ID'          then 0.95
            when 'EXPLICIT_NOTE'        then 0.90
            when 'EMAIL_VIA_SALESFORCE' then 0.85
            when 'EMAIL_EXACT'          then 0.80
            else 0.00
          end as decimal(3,2)) as match_confidence
        , '{{ match_rule_version }}' as match_rule_version
        , current_timestamp() as match_datetime
        , case when w.conflict_account_id is not null then 1 else 0 end as is_conflict_flag
        , case when w.conflict_account_id is not null then xxhash64(w.conflict_account_id, 'D365') end as conflict_customer_key
        , case
            when w.master_customer_id is not null then cast(null as string)
            when w.match_method = 'EMAIL_AMBIGUOUS' then 'AMBIGUOUS_EMAIL'
            when w.source_system = 'Salesforce' and w.source_identity_type = 'Account'
                 and w.source_status in ('Pending Approval', 'Denied', 'Inactive') then 'SOURCE_STATUS'
            when w.is_excluded_email_flag = 1
                 and (w.source_system in ('BigCommerce', 'Klaviyo') or (w.source_identity_type = 'Contact' and w.has_parent_link_flag = 0)) then 'EXCLUDED_EMAIL'
            else 'NO_CANDIDATE'
          end as unmatched_reason

        , w.m3_account_id
        , w.m4_account_id
        , w.m4_candidate_count
        , w.m5_account_id
        , w.m5_candidate_count
        , w.conflict_account_id

        , w.record_source_table
        , current_timestamp() as etl_insert_datetime
    from with_conflict w

)

select
      f.*
    , sha2(
        concat_ws('||',
            cast(f.customer_key as string),
            coalesce(f.master_customer_id, ''),
            f.match_method,
            cast(f.match_confidence as string),
            f.match_rule_version,
            cast(f.is_conflict_flag as string),
            coalesce(cast(f.conflict_customer_key as string), '')
        ), 256
      ) as identity_change_hash
from final f
