with customer_activity as (

    -- Invoice activity read off the raw D365 invoice silver tables, not
    -- fact_sales_invoice, so this model stays upstream of the facts that
    -- ref dim_customer. D365 only: BigCommerce rows never accrue invoices.
    select
          j.INVOICEACCOUNT as customer_id
        , max(t.INVOICEDATE) as most_recent_invoice_date
    from {{ ref('silver_d365_cust_invoice_trans') }} t
    inner join {{ ref('silver_d365_cust_invoice_jour') }} j
        on t.PARENTRECID = j.REC
    group by j.INVOICEACCOUNT

),

sfdc_dso as (

    -- silver_sfdc_account keeps every historical version of a Salesforce
    -- account (about 977K rows on 35K ids). Take the latest version per Id,
    -- drop deleted accounts and rows with no studio account number; that
    -- leaves one row per account number (checked live 2026-10-13).
    select
          trim(l.StudioAccountNumber__c) as customer_id
        , coalesce(l.DSO_Member__c and l.DSO_Status__c = 'a', false) as is_dso_member_flag  -- EDW-54 O2: member = DSO_Member__c true and DSO_Status__c = 'a'
        , case lower(trim(l.DSO_Status__c))
            when 'a' then 'Active'
            when 'i' then 'Inactive'
            when 'd' then 'D'  -- NEEDS CONFIRMATION: label for status d (14 accounts on 2026-10-13), kept as the raw code
            when 'c' then 'C'  -- NEEDS CONFIRMATION: label for status c (3 accounts on 2026-10-13), kept as the raw code
          end as dso_membership_status
    from (
        select
              s.*
            , row_number() over (
                partition by s.Id
                order by s.SystemModstamp desc, s.LastModifiedDate desc
              ) as rn
        from {{ ref('silver_sfdc_account') }} s
    ) l
    where l.rn = 1
      and coalesce(l.IsDeleted, false) = false
      and nullif(trim(l.StudioAccountNumber__c), '') is not null

),

d365_customer_base as (

    select

          c.ACCOUNTNUM   as customer_id
        , 'D365'         as source_system
        , 'silver_d365_customer_table' as record_source_table
        , c.ACCOUNTNUM   as d365_customer_id
        , cast(null as string) as bc_customer_id
        , cast(null as string) as sf_customer_id  -- Source once available: Salesforce customer source not yet wired -- Phase 2 per spec
        , c.ACCOUNTNUM   as customer_code  -- no distinct customer-code field on the native CustTable extract, separate from the account number

        , dp.NAME        as customer_name
        , cast(null as string) as first_name  -- CustTable/DirPartyTable BYOD extracts carry no person/organization discriminator to split a name into parts
        , cast(null as string) as last_name
        , dp.NAME        as company_name  -- D365 CustTable = wholesale/B2B accounts per spec Source Systems section; treated as an org name
        , dp.LOGISTICSELECTRONICADDRESS_EMAIL_LOCATOR as email
        , dp.LOGISTICSELECTRONICADDRESS_PHONE_LOCATOR as phone_primary

        , cast(null as string) as ship_to_address_line_1  -- Source once available: D365 LogisticsPostalAddress -- not yet ingested via BYOD, see dbt_sources_reference
        , cast(null as string) as ship_to_address_line_2  -- Source once available: D365 LogisticsPostalAddress
        , cast(null as string) as ship_to_city  -- Source once available: D365 LogisticsPostalAddress
        , cast(null as string) as ship_to_state_province  -- Source once available: D365 LogisticsPostalAddress
        , cast(null as string) as ship_to_postal_code  -- Source once available: D365 LogisticsPostalAddress
        , cast(null as string) as ship_to_country_code  -- Source once available: D365 LogisticsPostalAddress.CountryRegionId
        , cast(null as string) as bill_to_address_line_1  -- Source once available: D365 LogisticsPostalAddress
        , cast(null as string) as bill_to_city  -- Source once available: D365 LogisticsPostalAddress
        , cast(null as string) as bill_to_state_province  -- Source once available: D365 LogisticsPostalAddress
        , cast(null as string) as bill_to_postal_code  -- Source once available: D365 LogisticsPostalAddress
        , cast(null as string) as bill_to_country_code  -- Source once available: D365 LogisticsPostalAddress

        , 'Wholesale' as customer_type  -- C1: every D365 account is Wholesale
        , cast(null as string) as storefront_code  -- D365 accounts aren't ecommerce storefront customers

        , c.CURRENCY     as currency_code
        , c.PAYMTERMID   as d365_payment_terms  -- already available on CustTable; still nulled out below -- Phase 2 per spec
        , c.CREDITMAX    as d365_credit_limit_amount  -- already available on CustTable; still nulled out below -- Phase 2 per spec

        , case
            when c.BLOCKED <> 0 then 'Suspended'
            when a.most_recent_invoice_date is null then 'Prospect'
            when a.most_recent_invoice_date >= add_months(current_date(), -18) then 'Active'
            else 'Inactive'
          end as customer_status  -- C2 to C5: BLOCKED drives Suspended, then 18-month invoice window; Closed is not a value

        , cast(c.CREATEDDATE as date) as account_created_date

        , coalesce(d.is_dso_member_flag, false) as is_dso_member_flag  -- EDW-135 item 7: false when the account has no Salesforce match
        , d.dso_membership_status  -- NULL when the account has no Salesforce match

        , cast(null as boolean)   as is_abandoned_cart_email_consent_flag  -- BigCommerce only
        , cast(null as string)    as bc_tax_exempt_category  -- BigCommerce only
        , cast(null as timestamp) as bc_customer_created_datetime  -- BigCommerce only
        , cast(null as timestamp) as bc_customer_modified_datetime  -- BigCommerce only
        , cast(null as bigint)    as bc_customer_group_id  -- BigCommerce only
        , cast(null as string)    as bc_customer_group_name  -- BigCommerce only
        , cast(null as bigint)    as bc_origin_channel_id  -- BigCommerce only

    from {{ ref('silver_d365_customer_table') }} c
    left join {{ ref('silver_d365_dir_party') }} dp
        on c.PARTY = dp.RECID
    left join customer_activity a
        on c.ACCOUNTNUM = a.customer_id
    left join sfdc_dso d
        on c.ACCOUNTNUM = d.customer_id

),

bc_customer_group as (

    select
          g.store_code
        , g.id
        , g.name
    from {{ ref('silver_bigcommerce_customer_group') }} g

),

bc_customer_base as (

    -- Fivetran customer, one row per storefront account. customer_id is id + store (the bridge's
    -- BigCommerce identity id) because the same id exists in more than one store.
    select

          concat(cast(bc.id as string), bc.store_code) as customer_id
        , 'BigCommerce'  as source_system
        , 'silver_bigcommerce_customer' as record_source_table
        , cast(null as string) as d365_customer_id
        , cast(bc.id as string) as bc_customer_id
        , cast(null as string) as sf_customer_id  -- Source once available: Salesforce customer source not yet wired -- Phase 2 per spec
        , cast(null as string) as customer_code  -- no customer code in BigCommerce beyond the id itself

        , case
            when nullif(trim(bc.company), '') is not null then bc.company
            else trim(concat(coalesce(bc.first_name, ''), ' ', coalesce(bc.last_name, '')))
          end as customer_name
        , bc.first_name  as first_name
        , bc.last_name   as last_name
        , bc.company     as company_name
        , bc.email       as email
        , bc.phone       as phone_primary

        , cast(null as string) as ship_to_address_line_1  -- Source once available: BigCommerce customer address book is not landed
        , cast(null as string) as ship_to_address_line_2  -- Source once available: BigCommerce customer address book
        , cast(null as string) as ship_to_city  -- Source once available: BigCommerce customer address book
        , cast(null as string) as ship_to_state_province  -- Source once available: BigCommerce customer address book
        , cast(null as string) as ship_to_postal_code  -- Source once available: BigCommerce customer address book
        , cast(null as string) as ship_to_country_code  -- Source once available: BigCommerce customer address book
        , cast(null as string) as bill_to_address_line_1  -- Source once available: BigCommerce customer address book
        , cast(null as string) as bill_to_city  -- Source once available: BigCommerce customer address book
        , cast(null as string) as bill_to_state_province  -- Source once available: BigCommerce customer address book
        , cast(null as string) as bill_to_postal_code  -- Source once available: BigCommerce customer address book
        , cast(null as string) as bill_to_country_code  -- Source once available: BigCommerce customer address book

        , case
            when g.name is null then 'Unknown'
            when g.name in ('Rev_Up_Employee', 'Marketing Samples', 'TEST GROUP', 'UK Test') then 'Unknown'
            when g.name in ('Pending', 'Denied') then 'Consumer'
            else 'Wholesale'
          end as customer_type  -- C1 / EDW-147: BigCommerce customer group; Pending and Denied = Consumer, internal/test/unmapped = Unknown, every other group (incl. Inactive) = Wholesale
        , bc.store_code as storefront_code  -- US, CA, TT

        , cast(null as string) as currency_code  -- Source once available: currency is transaction-level in BigCommerce
        , cast(null as string) as d365_payment_terms  -- not applicable -- BigCommerce customers are not on D365 payment terms
        , cast(null as decimal(19,4)) as d365_credit_limit_amount  -- not applicable -- BigCommerce customers do not carry a D365 credit limit

        , 'Prospect' as customer_status  -- C2: BigCommerce rows never accrue invoices under their own key until BRIDGE_CUSTOMER_IDENTITY (EDW-116)

        , cast(bc.date_created as date) as account_created_date

        , cast(null as boolean) as is_dso_member_flag  -- Source once available: Salesforce joins on the D365 account number, so BigCommerce rows wait on BRIDGE_CUSTOMER_IDENTITY (EDW-116)
        , cast(null as string) as dso_membership_status  -- Source once available: same as is_dso_member_flag

        , bc.accepts_product_review_abandoned_cart_emails as is_abandoned_cart_email_consent_flag
        , bc.tax_exempt_category as bc_tax_exempt_category
        , bc.date_created        as bc_customer_created_datetime
        , bc.date_modified       as bc_customer_modified_datetime
        , bc.customer_group_id   as bc_customer_group_id
        , g.name                 as bc_customer_group_name
        , bc.origin_channel_id   as bc_origin_channel_id

    from {{ ref('silver_bigcommerce_customer') }} bc
    left join bc_customer_group g
        on g.store_code = bc.store_code
       and g.id = bc.customer_group_id

),

combined as (

    select * from d365_customer_base
    union all
    select * from bc_customer_base

),

final as (

    select

        -- Surrogate PK: derived only from the business key so it stays
        -- stable across future SCD2 versions of the same customer. No
        -- cross-system entity resolution yet -- see customer_id note below.
          xxhash64(c.customer_id, c.source_system) as customer_key

        , c.customer_id  -- NEEDS CONFIRMATION: Master ID strategy is still open per spec section 10 #1 -- this is each source system's own native ID, not a resolved cross-system identity. A customer who exists in both D365 and BigCommerce currently produces two DIM_CUSTOMER rows.
        , c.source_system
        , c.d365_customer_id
        , c.bc_customer_id
        , c.sf_customer_id
        , c.customer_code

        , coalesce(nullif(trim(c.customer_name), ''), 'Unknown') as customer_name  -- 'Unknown' when every source name is blank
        , c.first_name
        , c.last_name
        , c.company_name
        , sha2(lower(trim(c.email)), 256) as email_hash  -- never store raw email in the gold layer, per spec section 9
        , case
            when c.email is not null and instr(c.email, '@') > 0
            then substring(c.email, instr(c.email, '@') + 1)
          end as email_domain
        , c.phone_primary

        , c.ship_to_address_line_1
        , c.ship_to_address_line_2
        , c.ship_to_city
        , c.ship_to_state_province
        , c.ship_to_postal_code
        , c.ship_to_country_code
        , cast(null as bigint) as ship_to_country_key  -- Source once available: lookup against DIM_COUNTRY -- DIM_COUNTRY doesn't exist in this project yet

        , c.bill_to_address_line_1
        , c.bill_to_city
        , c.bill_to_state_province
        , c.bill_to_postal_code
        , c.bill_to_country_code

        , c.customer_type
        , cast(null as string) as person_type_code  -- Source once available: no person/organization-type discriminator on silver_d365_customer_table or silver_d365_dir_party -- business rule TBD, spec Recommended Next Steps #3
        , cast(null as string) as person_type_desc  -- Source once available: same as person_type_code
        , c.storefront_code
        , cast(null as bigint) as sales_channel_key  -- Source once available: DIM_SALES_CHANNEL FK -- Phase 2 per spec, DIM_SALES_CHANNEL doesn't exist in this project yet

        , cast(null as bigint) as customer_segment_key  -- Source once available: DIM_CUSTOMER_SEGMENT lookup -- spec recommends building it alongside this table (section 10 #5), not built in this delivery
        , c.is_dso_member_flag
        , c.dso_membership_status

        , cast(null as boolean) as is_loyalty_eligible_flag  -- v1.2: NULL until the loyalty exclusion list source is identified by Marketing -- spec section 11 (EDW-80); not defaulted to eligible
        , cast(null as string) as loyalty_exclusion_reason  -- v1.2: same open dependency as is_loyalty_eligible_flag -- spec section 11

        , c.customer_status
        , cast(null as boolean) as is_credit_hold_flag  -- Source once available: no credit-hold column identified on silver_d365_customer_table (CustTable BYOD extract) or the legacy analytics.d_customer table -- confirm source with Ops
        , cast(null as boolean) as is_tax_exempt_flag  -- Phase 2 per spec
        , cast(null as string) as tax_exempt_certificate  -- Phase 2 per spec

        , c.currency_code
        , cast(null as string) as payment_terms  -- already available as d365_payment_terms above (CustTable.PAYMTERMID) -- Phase 2 per spec, phase boundary governs not data availability
        , cast(null as decimal(19,4)) as credit_limit_amount  -- already available as d365_credit_limit_amount above (CustTable.CREDITMAX) -- Phase 2 per spec

        , cast(null as date) as first_order_date  -- Source once available: derived from a sales fact table -- Phase 2 per spec, no FACT_SALES_INVOICE exists in this project yet
        , cast(null as date) as most_recent_order_date  -- Source once available: same as first_order_date
        , c.account_created_date
        , cast(date_format(c.account_created_date, 'yyyyMMdd') as int) as account_created_date_key

        , cast(null as string) as geo_region  -- Source once available: standard state-to-region mapping table -- Phase 2 per spec, no mapping table exists in this project yet
        , c.ship_to_state_province as geo_state_province
        , cast(null as string) as geo_metro_area  -- Phase 3 per spec

        -- Hashes only the Type 2 attributes that can actually change today
        -- (per the spec's SCD2 Tracking Plan) -- extend this list as null
        -- placeholders above get wired to real sources.
        , sha2(
            concat_ws('||',
                coalesce(c.customer_type, ''),
                coalesce(c.customer_status, ''),
                coalesce(cast(c.is_dso_member_flag as string), ''),
                coalesce(c.dso_membership_status, '')
            ), 256
          ) as customer_change_hash

        , c.is_abandoned_cart_email_consent_flag
        , c.bc_tax_exempt_category
        , c.bc_customer_created_datetime
        , c.bc_customer_modified_datetime
        , c.bc_customer_group_id
        , c.bc_customer_group_name
        , c.bc_origin_channel_id

        , c.record_source_table
        , current_timestamp() as etl_insert_datetime

    from combined c

)

select * from final
