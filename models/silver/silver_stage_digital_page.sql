{{ config(materialized = 'table') }}

-- One row per property, host and path seen on a GA4 or Klaviyo onsite event, with its host role, page type and the
-- storefront product behind the URL, all resolved against today's rules and listing.

with

klaviyo_url as (

    select
          {{ page_host('e.page_url') }}                                         as page_host
        , {{ page_path('e.page_url') }}                                         as page_path
    from {{ ref('fact_marketing_event') }} e
    inner join {{ ref('dim_marketing_event_type') }} t
        on t.marketing_event_type_key = e.marketing_event_type_key
    where t.event_category = 'ONSITE'
      and e.page_url is not null

),

page as (

    select
          e.property_code
        , {{ page_host('e.page_location') }}                                    as page_host
        , {{ page_path('e.page_location') }}                                    as page_path
    from {{ ref('silver_ga4_events') }} e
    where {{ page_host('e.page_location') }} is not null

    union  -- distinct

    select
          h.property_code
        , k.page_host
        , k.page_path
    from klaviyo_url k
    left join {{ ref('ref_digital_property_host') }} h
        on h.host_role = 'STOREFRONT'
        and k.page_host like h.host_pattern
    where k.page_host is not null

),

-- a row naming the property wins over one that holds for every property
host as (

    select
          p.property_code
        , p.page_host
        , h.host_role                                                           as seed_host_role
    from (select distinct pg.property_code, pg.page_host from page pg) p
    left join {{ ref('ref_digital_property_host') }} h
        on p.page_host like h.host_pattern
        and (h.property_code is null or h.property_code = p.property_code)
    qualify row_number() over (
        partition by p.property_code, p.page_host
        order by case when h.property_code is not null then 1 else 2 end, h.host_pattern
    ) = 1

),

listing_product as (

    select
          l.store_code
        , l.product_url_key
        , min(l.bigcommerce_product_id)                                         as bigcommerce_product_id
    from {{ ref('dim_product_listing') }} l
    where l.product_url_key is not null
    group by l.store_code, l.product_url_key

),

listing_category as (

    select distinct
          c.store_code
        , trim(c.category_url_key)                                              as category_url_key
    from (
        select
              l.store_code
            , explode(split(concat_ws(', ', l.category_url_keys, l.brand_url_key), ', ')) as category_url_key
        from {{ ref('dim_product_listing') }} l
        where l.store_code is not null
    ) c
    where nullif(trim(c.category_url_key), '') is not null

),

resolved as (

    select
          p.property_code
        , p.page_host
        , p.page_path
        , h.seed_host_role is not null                                          as is_host_mapped
        , coalesce(h.seed_host_role, 'PREVIEW')                                 as host_role
        , pr.store_code
        , lp.bigcommerce_product_id
        , lc.category_url_key is not null                                       as is_category_page
    from page p
    inner join host h
        on h.property_code <=> p.property_code
        and h.page_host = p.page_host
    left join {{ ref('dim_digital_property') }} pr
        on pr.property_code = p.property_code
    left join listing_product lp
        on lp.store_code = pr.store_code
        and lp.product_url_key = p.page_path
    left join listing_category lc
        on lc.store_code = pr.store_code
        and lc.category_url_key = p.page_path

)

select
      r.property_code
    , r.page_host
    , r.page_path
    , r.is_host_mapped
    , r.host_role
    , coalesce(u.page_type, 'CONTENT')                                          as page_type
    , case
        when r.host_role = 'STOREFRONT' and r.bigcommerce_product_id is not null
        then xxhash64(r.store_code, r.bigcommerce_product_id)
        else {{ unknown_member_key() }}
      end                                                                       as bigcommerce_product_key
    , {{ audit_columns() }}
from resolved r
left join {{ ref('ref_digital_page_type_rule') }} u
    on (u.property_code is null or u.property_code = r.property_code)
    and case u.match_type
          when 'HOST_ROLE' then r.host_role = u.match_value
          when 'EXACT' then r.page_path = u.match_value
          when 'PREFIX' then startswith(r.page_path, u.match_value)
          when 'LISTING_PRODUCT' then r.bigcommerce_product_id is not null
          when 'LISTING_CATEGORY' then r.is_category_page
        end
qualify row_number() over (partition by r.property_code, r.page_host, r.page_path order by u.rule_priority nulls last) = 1
