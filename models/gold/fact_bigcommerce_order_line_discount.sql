with

discount as (

    select d.*
    from {{ ref('silver_bigcommerce_order_product_discount') }} d

),

line as (

    select
          l.bigcommerce_order_line_key
        , l.store_code
        , l.bigcommerce_order_line_id
        , l.bigcommerce_order_key
        , l.bigcommerce_order_id
        , l.bigcommerce_customer_key
        , l.customer_key
        , l.bigcommerce_variant_key
        , l.product_key
        , l.sales_channel_key
        , l.order_date_key
        , l.order_date
        , l.is_sale_order
        , l.currency_code
        , l.fx_rate_to_usd
    from {{ ref('fact_bigcommerce_order_line') }} l

),

order_coupon as (

    select
          oc.store_code
        , oc.order_id
        , oc.code
        , min(oc.coupon_id) as coupon_id
    from {{ ref('silver_bigcommerce_order_coupon') }} oc
    group by oc.store_code, oc.order_id, oc.code

),

promotion as (

    -- same resolution as fact_discount_application: coupons to their coupon row, promotion-engine
    -- discounts to their bc_promotion_id row, manual discounts to NO_PROMOTION
    select
          p.promotion_key
        , p.source_storefront_code
        , p.source_promotion_id
        , p.bc_promotion_id
    from {{ ref('dim_promotion') }} p
    where p.version_number = 1
      and p.source_system = 'BigCommerce'

),

final as (

    select
          xxhash64(d.store_code, d.order_product_id, d.id)                  as bigcommerce_order_line_discount_key
        , l.bigcommerce_order_line_key
        , l.bigcommerce_order_key
        , d.store_code
        , l.bigcommerce_order_id
        , d.order_product_id                                                as bigcommerce_order_line_id
        , l.bigcommerce_customer_key
        , l.customer_key
        , l.bigcommerce_variant_key
        , l.product_key
        , l.sales_channel_key
        , l.order_date_key
        , case
            when d.code is not null then coalesce(pc.promotion_key, {{ unknown_member_key() }})
            when d.id = 'manual-discount' then {{ default_member_key() }}
            else coalesce(pp.promotion_key, {{ unknown_member_key() }})
          end                                                               as promotion_key
        , 'BigCommerce'                                                     as source_system
        , l.order_date
        , l.is_sale_order
        , d.id                                                              as bigcommerce_discount_id
        , d.name                                                            as discount_name
        , d.code                                                            as coupon_code
        , d.target                                                          as discount_target
        , d.code is not null                                                as is_coupon_discount
        , l.currency_code
        , l.fx_rate_to_usd
        , {{ amount('d.amount') }}                                          as discount_amount
        , {{ amount('d.amount * l.fx_rate_to_usd') }}                       as discount_amount_usd
        , 'phoenix_raw.big_commerce_' || lower(d.store_code) || '.order_product_discount' as record_source_table
        , {{ audit_columns() }}
    from discount d
    inner join line l
        on l.store_code = d.store_code
        and l.bigcommerce_order_line_id = d.order_product_id
    left join order_coupon oc
        on oc.store_code = d.store_code
        and oc.order_id = l.bigcommerce_order_id
        and oc.code = d.code
    left join promotion pc
        on pc.source_storefront_code = d.store_code
        and pc.source_promotion_id = cast(oc.coupon_id as string)
    left join promotion pp
        on pp.source_storefront_code = d.store_code
        and pp.bc_promotion_id = d.id
        and d.code is null

)

select * from final
