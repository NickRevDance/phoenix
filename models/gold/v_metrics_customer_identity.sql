{{ config(materialized = 'view') }}

with identity as (

    select b.*
    from {{ ref('v_bridge_customer_identity_current') }} b

),

d365_multi_bc as (

    -- D365 accounts that more than one BigCommerce login resolves to.
    select count(*) as d365_accounts_with_multiple_bc_identities
    from (
        select i.master_customer_id
        from identity i
        where i.source_system = 'BigCommerce'
          and i.master_customer_id is not null
        group by i.master_customer_id
        having count(*) > 1
    ) m

),

bc_multi_d365 as (

    -- BigCommerce logins whose email, before exclusions and precedence, sits on more than one D365 account.
    select count(*) as bc_identities_matching_multiple_d365
    from identity i
    inner join (
        select d.source_email_hash
        from identity d
        where d.source_system = 'D365'
          and d.source_email_hash is not null
        group by d.source_email_hash
        having count(*) > 1
    ) s
        on i.source_email_hash = s.source_email_hash
    where i.source_system = 'BigCommerce'

),

by_source as (

    select
          i.source_system
        , i.source_identity_type
        , count(*) as identities
        , sum(case when i.customer_key <> {{ unknown_member_key() }} then 1 else 0 end) as matched
        , sum(case when i.match_method = 'MANUAL_OVERRIDE' then 1 else 0 end)      as matched_manual_override
        , sum(case when i.match_method = 'IDENTITY' then 1 else 0 end)             as matched_identity
        , sum(case when i.match_method = 'EXPLICIT_ID' then 1 else 0 end)          as matched_explicit_id
        , sum(case when i.match_method = 'EXPLICIT_NOTE' then 1 else 0 end)        as matched_explicit_note
        , sum(case when i.match_method = 'EMAIL_VIA_SALESFORCE' then 1 else 0 end) as matched_email_via_salesforce
        , sum(case when i.match_method = 'EMAIL_EXACT' then 1 else 0 end)          as matched_email_exact
        , sum(case when i.match_method = 'EMAIL_AMBIGUOUS' then 1 else 0 end)      as ambiguous
        , sum(case when i.unmatched_reason = 'NO_CANDIDATE' then 1 else 0 end)     as unmatched_no_candidate
        , sum(case when i.unmatched_reason = 'AMBIGUOUS_EMAIL' then 1 else 0 end)  as unmatched_ambiguous_email
        , sum(case when i.unmatched_reason = 'EXCLUDED_EMAIL' then 1 else 0 end)   as unmatched_excluded_email
        , sum(case when i.unmatched_reason = 'SOURCE_STATUS' then 1 else 0 end)    as unmatched_source_status
        , sum(case when i.unmatched_reason = 'NOT_YET_LANDED' then 1 else 0 end)   as unmatched_not_yet_landed
        , sum(i.is_conflict_flag) as conflicts
    from identity i
    group by i.source_system, i.source_identity_type

),

final as (

    select
          s.source_system
        , s.source_identity_type
        , s.identities
        , s.matched
        , cast(s.matched / nullif(s.identities, 0) as decimal(7,4)) as match_rate
        , s.matched_manual_override
        , s.matched_identity
        , s.matched_explicit_id
        , s.matched_explicit_note
        , s.matched_email_via_salesforce
        , s.matched_email_exact
        , s.ambiguous
        , s.unmatched_no_candidate
        , s.unmatched_ambiguous_email
        , s.unmatched_excluded_email
        , s.unmatched_source_status
        , s.unmatched_not_yet_landed
        , s.conflicts
        , case when s.source_system = 'BigCommerce' then m.d365_accounts_with_multiple_bc_identities end as d365_accounts_with_multiple_bc_identities
        , case when s.source_system = 'BigCommerce' then x.bc_identities_matching_multiple_d365 end as bc_identities_matching_multiple_d365
        , current_date() as metric_date
    from by_source s
    cross join d365_multi_bc m
    cross join bc_multi_d365 x

)

select * from final
