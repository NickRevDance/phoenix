{{ config(materialized = 'table') }}

with d365_account as (

    select
          'D365'                                   as source_system
        , 'Account'                                as source_identity_type
        , c.ACCOUNTNUM                             as source_identity_id
        , cast(null as string)                     as source_storefront_code
        , nullif(lower(trim(dp.LOGISTICSELECTRONICADDRESS_EMAIL_LOCATOR)), '') as email_clean
        , cast(null as string)                     as source_status
        , cast(c.CREATEDDATE as date)              as source_created_date
        , c.ACCOUNTNUM                             as explicit_account_id
        , 'silver_d365_customer_table'             as record_source_table
    from {{ ref('silver_d365_customer_table') }} c
    left join {{ ref('silver_d365_dir_party') }} dp
        on c.PARTY = dp.RECID

),

bc_customer as (

    select
          'BigCommerce'                            as source_system
        , 'Customer'                               as source_identity_type
        , coalesce(bc.uniquekey, concat(cast(bc.customer_id as string), bc.store)) as source_identity_id  -- customer_id + store; customer_id alone repeats across the US and CA stores. uniquekey lands blank on brand-new customers until the next sync fills it
        , bc.store                                 as source_storefront_code
        , nullif(lower(trim(bc.email)), '')        as email_clean
        , cast(bc.customer_group_id as string)     as source_status
        , cast(bc.date_created as date)            as source_created_date
        , nullif(regexp_extract(bc.notes, '(RD[0-9]{6})', 1), '') as explicit_account_id  -- M3: RD-number written in the customer notes
        , 'silver_bc_customer'                     as record_source_table
    from {{ ref('silver_bc_customer') }} bc

),

sfdc_account_current as (

    select
          a.Id
        , a.PrimaryStudioEmail__c
        , a.StudioAccountNumber__c
        , a.Account_Status__c
        , a.CreatedDate
    from {{ ref('silver_sfdc_account') }} a
    where a.__END_AT is null
      and coalesce(a.IsDeleted, false) = false

),

sfdc_account as (

    select
          'Salesforce'                             as source_system
        , 'Account'                                as source_identity_type
        , a.Id                                     as source_identity_id
        , cast(null as string)                     as source_storefront_code
        , nullif(lower(trim(a.PrimaryStudioEmail__c)), '') as email_clean
        , a.Account_Status__c                      as source_status
        , cast(a.CreatedDate as date)              as source_created_date
        , nullif(trim(a.StudioAccountNumber__c), '') as explicit_account_id  -- M2
        , 'silver_sfdc_account'                    as record_source_table
    from sfdc_account_current a

),

sfdc_contact as (

    select
          'Salesforce'                             as source_system
        , 'Contact'                                as source_identity_type
        , ct.Id                                    as source_identity_id
        , cast(null as string)                     as source_storefront_code
        , nullif(lower(trim(ct.Email)), '')        as email_clean
        , cast(null as string)                     as source_status
        , cast(ct.CreatedDate as date)             as source_created_date
        , nullif(trim(a.StudioAccountNumber__c), '') as explicit_account_id  -- M2 through AccountId
        , 'silver_sfdc_contact'                    as record_source_table
        , ct.AccountId
    from {{ ref('silver_sfdc_contact') }} ct
    left join sfdc_account_current a
        on ct.AccountId = a.Id
    where coalesce(ct.IsDeleted, false) = false

),

klaviyo_profile as (

    select
          'Klaviyo'                                as source_system
        , 'Profile'                                as source_identity_type
        , k.id                                     as source_identity_id
        , cast(null as string)                     as source_storefront_code
        , nullif(lower(trim(k.email)), '')         as email_clean
        , cast(null as string)                     as source_status
        , cast(k.created as date)                  as source_created_date
        , nullif(trim(k.custom_studio_id), '')     as explicit_account_id  -- D365 account number written on the profile
        , 'silver_klaviyo_person'                  as record_source_table
    from {{ ref('silver_klaviyo_person') }} k

),

combined as (

    select d.*, cast(null as int) as has_parent_link_flag from d365_account d
    union all
    select b.*, cast(null as int) as has_parent_link_flag from bc_customer b
    union all
    select s.*, cast(null as int) as has_parent_link_flag from sfdc_account s
    union all
    select k.*, cast(null as int) as has_parent_link_flag from klaviyo_profile k
    union all
    select
          c.source_system
        , c.source_identity_type
        , c.source_identity_id
        , c.source_storefront_code
        , c.email_clean
        , c.source_status
        , c.source_created_date
        , c.explicit_account_id
        , c.record_source_table
        , case when c.AccountId is not null then 1 else 0 end as has_parent_link_flag
    from sfdc_contact c

),

final as (

    select
          xxhash64(c.source_system, c.source_identity_type, c.source_identity_id) as customer_identity_key
        , c.source_system
        , c.source_identity_type
        , c.source_identity_id
        , c.source_storefront_code
        , sha2(c.email_clean, 256)                              as source_email_hash
        , nullif(substring_index(c.email_clean, '@', -1), c.email_clean) as source_email_domain
        , c.source_status
        , c.source_created_date
        , c.explicit_account_id
        , c.has_parent_link_flag
        , c.record_source_table
    from combined c

)

select * from final
