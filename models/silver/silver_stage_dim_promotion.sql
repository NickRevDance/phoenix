with d365_contractual_pricing as (

    select
          'D365' as source_system
        , cast(null as string) as source_storefront_code
        , cast(p.RECID as string) as source_promotion_id
        , cast(p.RECID as string) as promotion_code  -- no separate human-readable code exists on PriceDiscTable trade agreement lines; RECID doubles as the traceable identifier
        , concat_ws(' - ', 'D365 Contractual Pricing', coalesce(nullif(trim(p.ACCOUNTRELATION), ''), 'ALL ACCOUNTS'), coalesce(nullif(trim(p.ITEMRELATION), ''), 'ALL ITEMS')) as promotion_name
        , cast(null as string) as promotion_description  -- Source once available: PriceDiscTable has no free-text description field
        , 'CONTRACTUAL_PRICING' as promotion_class
        , 'PERCENT_OFF' as promotion_mechanism  -- customer-group agreements are percent-off only: 219 of 241 ACCOUNTCODE = 1 rows carry PERCENT1, the other 22 are 0% and none carry AMOUNT (2026-09-23)
        , 'TRADE_AGREEMENT' as discount_type_default
        , {{ amount('coalesce(p.PERCENT1, 0) / 100') }} as discount_value  -- decimal proportion per spec (0.1600 = 16 percent); PERCENT1 is a whole percent
        , 'PERCENT' as discount_value_unit
        , case when p.FROMDATE = date('1900-01-01') then cast(null as date) else cast(p.FROMDATE as date) end as promotion_start_date
        , case when p.TODATE = date('1900-01-01') then cast(null as date) else cast(p.TODATE as date) end as promotion_end_date
        , 'Company' as funding_source_default  -- NEEDS CONFIRMATION: assumes trade agreements are company-funded customer pricing, not a vendor rebate -- override via promotion_enrichment if Finance says otherwise
        , cast(null as bigint) as vendor_key
        , cast(null as string) as promotion_group_code  -- Open Decision D4: pending Marketing-maintained rollup
        , cast(null as string) as bc_promotion_id
        , cast(null as string) as bc_coupon_id
        , cast(null as string) as generic_coupon_code
        , 'silver_d365_price_disc_table_sales' as record_source

    from {{ ref('silver_d365_price_disc_table_sales') }} p
    where p.ACCOUNTCODE = 1  -- customer-group agreements only; ACCOUNTCODE = 2 rows are list price and belong to fact_product_price

),

manual_seed as (

    select
          'Manual Seed' as source_system
        , nullif(trim(m.source_storefront_code), '') as source_storefront_code
        , m.source_promotion_id
        , m.promotion_code
        , m.promotion_name
        , m.promotion_description
        , m.promotion_class
        , m.promotion_mechanism
        , m.discount_type_default
        , {{ amount('m.discount_value') }} as discount_value  -- seed values follow the same rule: percentages as decimal proportions
        , case m.promotion_mechanism when 'PERCENT_OFF' then 'PERCENT' when 'AMOUNT_OFF' then 'AMOUNT' end as discount_value_unit
        , cast(nullif(m.promotion_start_date, '') as date) as promotion_start_date
        , cast(nullif(m.promotion_end_date, '') as date) as promotion_end_date
        , m.funding_source_default
        , cast(m.vendor_key as bigint) as vendor_key
        , m.promotion_group_code
        , cast(null as string) as bc_promotion_id
        , cast(null as string) as bc_coupon_id
        , cast(null as string) as generic_coupon_code
        , 'promotion_manual' as record_source

    from {{ ref('promotion_manual') }} m

),

bigcommerce_coupon as (

    -- One row per coupon per storefront. Promotion-engine definitions are not in the Fivetran connector, so
    -- a 'promotion' type coupon carries its code here and its terms stay on the BigCommerce promotion.
    select
          'BigCommerce' as source_system
        , c.store_code as source_storefront_code
        , cast(c.id as string) as source_promotion_id
        , c.code as promotion_code
        , coalesce(c.name, c.code) as promotion_name
        , cast(null as string) as promotion_description
        , 'MARKETING_PROMOTION' as promotion_class
        , case c.type
            when 'percentage_discount' then 'PERCENT_OFF'
            when 'per_item_discount' then 'AMOUNT_OFF'
            when 'per_total_discount' then 'AMOUNT_OFF'
            when 'free_shipping' then 'FREE_SHIPPING'
          end as promotion_mechanism  -- NULL on 'promotion' coupons: the mechanism is on the BigCommerce promotion, which is not landed
        , case when c.type = 'free_shipping' then 'FREE_SHIPPING' else 'COUPON' end as discount_type_default
        , case
            when c.type = 'percentage_discount' then {{ amount('c.amount / 100') }}
            when c.type in ('per_item_discount', 'per_total_discount') then {{ amount('c.amount') }}
          end as discount_value
        , case
            when c.type = 'percentage_discount' then 'PERCENT'
            when c.type in ('per_item_discount', 'per_total_discount') then 'AMOUNT'
          end as discount_value_unit
        , c.created_date as promotion_start_date  -- coupons carry no start date; the creation date stands in
        , c.expires_date as promotion_end_date
        , 'Company' as funding_source_default
        , cast(null as bigint) as vendor_key
        , cast(null as string) as promotion_group_code  -- Open Decision D4
        , cast(null as string) as bc_promotion_id
        , cast(c.id as string) as bc_coupon_id
        , c.code as generic_coupon_code
        , 'silver_bigcommerce_coupon' as record_source

    from {{ ref('silver_bigcommerce_coupon') }} c

),

bigcommerce_promotion_observed as (

    -- Promotion-engine discounts carry a numeric id and no coupon code. The promotion master is not in the
    -- Fivetran connector, so a promotion is known only from the order discounts that used it.
    select
          d.store_code
        , d.id
        , d.target
        , d.name
        , o.date_created
    from {{ ref('silver_bigcommerce_order_product_discount') }} d
    inner join {{ ref('silver_bigcommerce_order_product') }} op
        on op.store_code = d.store_code
       and op.id = d.order_product_id
    inner join {{ ref('silver_bigcommerce_orders') }} o
        on o.store_code = op.store_code
       and o.id = op.order_id
    where d.id rlike '^[0-9]+$'
      and d.code is null

),

bigcommerce_promotion as (

    -- One row per promotion id per storefront. Ids are reused and renamed over time, so the latest observed
    -- name stands (a rename versions the row). Coupon and promotion ids overlap, hence the prefixed source id.
    select
          'BigCommerce' as source_system
        , p.store_code as source_storefront_code
        , concat('promotion-', p.id) as source_promotion_id
        , cast(null as string) as promotion_code  -- automatic promotion, no code
        , max_by(p.name, p.date_created) as promotion_name
        , cast(null as string) as promotion_description
        , 'MARKETING_PROMOTION' as promotion_class
        , cast(null as string) as promotion_mechanism  -- terms live on the BigCommerce promotion, which is not landed
        , case max_by(p.target, p.date_created) when 'order' then 'HEADER_DISCOUNT' else 'LINE_DISCOUNT' end as discount_type_default
        , cast(null as decimal(38,6)) as discount_value
        , cast(null as string) as discount_value_unit
        , cast(min(p.date_created) as date) as promotion_start_date  -- first order that used it; no start date is landed
        , cast(null as date) as promotion_end_date
        , 'Company' as funding_source_default
        , cast(null as bigint) as vendor_key
        , cast(null as string) as promotion_group_code  -- Open Decision D4
        , p.id as bc_promotion_id
        , cast(null as string) as bc_coupon_id
        , cast(null as string) as generic_coupon_code
        , 'silver_bigcommerce_order_product_discount' as record_source

    from bigcommerce_promotion_observed p
    group by p.store_code, p.id

),

unioned as (

    select * from d365_contractual_pricing
    union all
    select * from manual_seed
    union all
    select * from bigcommerce_coupon
    union all
    select * from bigcommerce_promotion

),

enriched as (

    select
          u.source_system
        , u.source_storefront_code
        , u.source_promotion_id
        , u.promotion_code
        , u.promotion_name
        , u.promotion_description
        , u.promotion_class
        , u.promotion_mechanism
        , u.discount_type_default
        , u.discount_value
        , u.discount_value_unit
        , u.promotion_start_date
        , u.promotion_end_date
        , coalesce(e.funding_source_default_override, u.funding_source_default) as funding_source_default
        , coalesce(cast(e.vendor_key_override as bigint), u.vendor_key) as vendor_key
        , coalesce(e.promotion_group_code_override, u.promotion_group_code) as promotion_group_code
        , u.bc_promotion_id
        , u.bc_coupon_id
        , u.generic_coupon_code
        , u.record_source

    from unioned u
    left join {{ ref('promotion_enrichment') }} e
        on e.source_system = u.source_system
       and coalesce(nullif(trim(e.source_storefront_code), ''), 'NA') = coalesce(u.source_storefront_code, 'NA')
       and e.source_promotion_id = u.source_promotion_id

),

final as (

    select
          e.*
        , concat_ws('|', e.source_system, coalesce(e.source_storefront_code, 'NA'), e.source_promotion_id) as promotion_business_key
        , {{ generate_row_hash([
              "coalesce(e.promotion_code, '')",
              "coalesce(e.promotion_name, '')",
              "coalesce(e.promotion_description, '')",
              "coalesce(e.promotion_class, '')",
              "coalesce(e.promotion_mechanism, '')",
              "coalesce(e.discount_type_default, '')",
              "coalesce(cast(e.discount_value as string), '')",
              "coalesce(e.discount_value_unit, '')",
              "coalesce(cast(e.promotion_start_date as string), '')",
              "coalesce(cast(e.promotion_end_date as string), '')",
              "coalesce(e.funding_source_default, '')",
              "coalesce(cast(e.vendor_key as string), '')",
              "coalesce(e.promotion_group_code, '')"
          ]) }} as promotion_change_hash
        , current_timestamp() as etl_insert_datetime

    from enriched e

)

select * from final
