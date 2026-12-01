{{ config(materialized = 'view') }}

-- Salesforce Account to DIM_CUSTOMER: the D365 customer number first, then the BigCommerce customer id in the store
-- the account currency points to (USD = US, CAD = CA), then the BigCommerce id when it exists in only one store, else -1.

with account as (

    select

          a.Id as sfdc_account_id
        , nullif(trim(a.StudioAccountNumber__c), '') as studio_account_number
        , nullif(trim(a.BC_Customer_Id__c), '') as bc_customer_id
        , case a.CurrencyIsoCode when 'USD' then 'US' when 'CAD' then 'CA' end as bc_store_code

    from {{ ref('silver_sfdc_account') }} a
    where a.__END_AT is null

),

d365_customer as (

    select
          c.customer_key
        , c.d365_customer_id
    from {{ ref('v_dim_customer_current') }} c
    where c.source_system = 'D365'

),

bc_customer as (

    select
          c.customer_key
        , c.bc_customer_id
        , c.storefront_code
    from {{ ref('v_dim_customer_current') }} c
    where c.source_system = 'BigCommerce'

),

bc_single_store as (

    select
          bc_customer_id
        , min(customer_key) as customer_key
    from bc_customer
    group by bc_customer_id
    having count(*) = 1

),

final as (

    select

          a.sfdc_account_id
        , coalesce(d.customer_key, b.customer_key, bs.customer_key, cast({{ unknown_member_key() }} as bigint)) as customer_key
        , case
            when d.customer_key is not null then 'D365'
            when coalesce(b.customer_key, bs.customer_key) is not null then 'BigCommerce'
            else 'Unmatched'
          end as customer_match_source
        , a.studio_account_number
        , a.bc_customer_id

    from account a
    left join d365_customer d
        on d.d365_customer_id = a.studio_account_number
    left join bc_customer b
        on b.bc_customer_id = a.bc_customer_id
        and b.storefront_code = a.bc_store_code
    left join bc_single_store bs
        on bs.bc_customer_id = a.bc_customer_id

)

select * from final
