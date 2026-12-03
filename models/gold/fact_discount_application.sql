{{ config(
    materialized = 'incremental',
    unique_key = 'discount_line_key',
    incremental_strategy = 'merge',
    on_schema_change = 'sync_all_columns',
    merge_update_columns = ['product_key', 'etl_update_datetime'],
    full_refresh = var('restate_fact_discount_application', false)
) }}

-- EDW-132: insert-only by construction (spec 4.11). On a matched row the merge updates only the
-- self-heal product_key and etl_update_datetime; every business column and etl_insert_datetime hold.
--
-- Decision F4b (Dec 2, 2026; FACT_DISCOUNT_APPLICATION Decision Record v1.0 - Decision F4b):
--   Rule 1  the D365 agreement and F4a matches read the line discount group on the sales order
--           (SalesTable.LINEDISC), not the customer's group today
--   Rule 2  a credit linked to its original sale line is classified as that sale line is, BigCommerce split included
--   Rule 3  on the nightly merge a line already in the table is re-emitted as written (only product_key refreshes),
--           so it keeps the row shape it was first written with
--   Rule 4  --full-refresh does not rebuild this model. A planned restatement runs with
--           --vars '{restate_fact_discount_application: true}' and is recorded in the spec

with parent as (

    select

          i.sales_invoice_key
        , i.d365_invoice_rec_id
        , i.invoice_id
        , i.invoice_line_number
        , i.order_id
        , i.order_line_number
        , i.invoice_date
        , i.invoice_date_key
        , i.order_date_key
        , i.product_key
        , i.customer_key
        , i.sales_channel_key
        , i.invoiced_qty
        , i.unit_price
        , i.gross_sales_amount
        , i.line_discount_amount
        , i.header_discount_allocated
        , i.total_discount_amount
        , i.transaction_currency_code
        , i.etl_source_modified_datetime

    from {{ ref('fact_sales_invoice') }} i

    where i.total_discount_amount <> 0

    {% if is_incremental() %}
      and (
            i.etl_source_modified_datetime > (select coalesce(max(t.etl_source_modified_datetime), timestamp('1900-01-01')) from {{ this }} t) - interval 2 days
            or i.sales_invoice_key in (select t.sales_invoice_key from {{ this }} t where t.product_key = '-1')  -- same self-heal as the parent so an Unknown product resolves here too
          )
    {% endif %}

),

{% if is_incremental() %}
existing as (

    -- F4b Rule 3: lines in this run that are already in the table. They are re-emitted as written, not reclassified.
    select t.*
    from {{ this }} t
    where t.sales_invoice_key in (select p.sales_invoice_key from parent p)

),
{% endif %}

new_line as (

    -- lines classified in this run: every line on a restatement, only lines not yet in the table on the nightly merge
    select p.*
    from parent p
    {% if is_incremental() %}
    where p.sales_invoice_key not in (select e.sales_invoice_key from existing e)
    {% endif %}

),

line_context as (

    -- F4b Rule 1: the sales order's line discount group (as D365 stamped it when the order was created) and the
    -- item's sales discount group drive the D365 agreement and F4a matches. No fallback to the customer's group today.
    select

          p.sales_invoice_key
        , st.LINEDISC          as order_disc_group
        , ig.item_disc_group

    from new_line p

    left join {{ ref('silver_d365_cust_invoice_trans') }} tr
        on p.d365_invoice_rec_id = tr.RECID

    left join {{ ref('silver_d365_sales_table') }} st
        on p.order_id = st.SALESID  -- silver keeps a deleted order's header (is_deleted, EDW-177); deliberately not filtered

    left join {{ ref('silver_d365_item_sales_disc_group') }} ig
        on tr.ITEMID = ig.ITEMID

),

agreement as (

    -- customer-group agreements only, same filter as DIM_PROMOTION
    select

          a.RECID
        , a.ACCOUNTRELATION
        , a.ITEMRELATION
        , a.PERCENT1
        , case when a.FROMDATE = date('1900-01-01') then cast(null as date) else cast(a.FROMDATE as date) end as from_date
        , case when a.TODATE = date('1900-01-01') then cast(null as date) else cast(a.TODATE as date) end as to_date

    from {{ ref('silver_d365_price_disc_table_sales') }} a

    where a.MODULE = 1
      and a.ACCOUNTCODE = 1

),

matched as (

    -- an invoice line resolves to an agreement when the order's group + item group match, the agreement is
    -- in force at invoice date, and the agreement percent ties to the realized discount percent (+/- 0.5 pt).
    -- Ties between duplicate agreement rows go to the lowest RECID.
    select

          p.sales_invoice_key
        , a.RECID as agreement_recid
        , a.ACCOUNTRELATION as agreement_disc_group
        , a.PERCENT1 as agreement_percent
        , 'D365' as promotion_source_system
        , cast(a.RECID as string) as promotion_source_id
        , row_number() over (partition by p.sales_invoice_key order by a.RECID) as rn

    from new_line p

    inner join line_context lc
        on p.sales_invoice_key = lc.sales_invoice_key

    inner join agreement a
        on lc.order_disc_group = a.ACCOUNTRELATION
        and lc.item_disc_group = a.ITEMRELATION
        and (a.from_date is null or a.from_date <= p.invoice_date)
        and (a.to_date is null or a.to_date >= p.invoice_date)

    where p.gross_sales_amount <> 0
      and abs(abs(p.line_discount_amount / p.gross_sales_amount) * 100 - a.PERCENT1) < 0.5

),

group_rate as (

    -- Decision F4a: standing group rates with no D365 agreement row. Same tie rule (+/- 0.5 pt), orders before the seed's date bound.
    -- A D365 agreement match keeps priority, so only lines left unmatched are considered here. F4b: the order's group.
    select

          p.sales_invoice_key
        , 'Manual Seed' as promotion_source_system
        , r.promotion_source_id
        , r.customer_disc_group
        , row_number() over (partition by p.sales_invoice_key order by r.rate_row_id) as rn

    from new_line p

    inner join line_context lc
        on p.sales_invoice_key = lc.sales_invoice_key

    inner join {{ ref('discount_group_rate') }} r
        on lc.order_disc_group = r.customer_disc_group
        and lc.item_disc_group = r.item_disc_group

    left join matched m
        on p.sales_invoice_key = m.sales_invoice_key
        and m.rn = 1

    where m.sales_invoice_key is null
      and p.gross_sales_amount <> 0
      and p.order_date_key > 0
      and p.order_date_key < r.order_date_before_key
      and abs(abs(p.line_discount_amount / p.gross_sales_amount) * 100 - r.rate_percent) < 0.5

),

promotion as (

    select

          d.promotion_key
        , d.source_system
        , coalesce(d.source_storefront_code, 'NA') as source_storefront_code
        , d.source_promotion_id
        , d.bc_promotion_id

    from {{ ref('dim_promotion') }} d

    where d.version_number = 1  -- fact key resolution house rule: latest version, not is_current_row
      and d.source_system in ('D365', 'Manual Seed', 'BigCommerce')  -- Manual Seed carries the F4a group-rate promotions

),

bc_order as (

    -- D365 order to BigCommerce order, from SalesTable.REVINTEGRATIONID
    select

          s.SALESID
        , s.bigcommerce_store_code
        , s.bigcommerce_order_id

    from {{ ref('silver_d365_sales_table') }} s

    where s.bigcommerce_order_id is not null

),

bc_component as (

    -- BigCommerce discounts per order + product: one row per discount (promotion id, coupon code or manual discount),
    -- pooled across the order's lines for the same product so it matches the invoice line's grain.
    select

          l.store_code
        , l.bigcommerce_order_id
        , l.product_key
        , case when d.code is not null then concat('BC:', d.id, ':', d.code) else concat('BC:', d.id) end as discount_source_field
        , d.id as bc_discount_id
        , d.code as coupon_code
        , d.target as bc_discount_target
        , max(d.name) as bc_discount_name
        , min(oc.coupon_id) as bc_coupon_id
        , sum(d.amount) as bc_discount_amount

    from {{ ref('silver_bigcommerce_order_product_discount') }} d

    inner join {{ ref('fact_bigcommerce_order_line') }} l
        on d.store_code = l.store_code
        and d.order_product_id = l.bigcommerce_order_line_id

    left join {{ ref('silver_bigcommerce_order_coupon') }} oc
        on d.store_code = oc.store_code
        and l.bigcommerce_order_id = oc.order_id
        and d.code = oc.code

    where l.product_key <> '-1'
      and d.amount <> 0

    group by
          l.store_code
        , l.bigcommerce_order_id
        , l.product_key
        , d.id
        , d.code
        , d.target

),

bc_candidate as (

    -- A line discount with no D365 agreement or F4a match is split across the BigCommerce discounts on the same order
    -- and product. A D365 agreement or F4a match keeps priority, so the F4 baseline is unchanged.
    select

          p.sales_invoice_key
        , p.line_discount_amount
        , c.store_code
        , c.discount_source_field
        , c.bc_discount_id
        , c.coupon_code
        , c.bc_discount_target
        , c.bc_discount_name
        , c.bc_coupon_id
        , c.bc_discount_amount
        , sum(c.bc_discount_amount) over (partition by p.sales_invoice_key) as bc_pool_amount

    from new_line p

    inner join bc_order o
        on p.order_id = o.SALESID

    inner join bc_component c
        on o.bigcommerce_store_code = c.store_code
        and o.bigcommerce_order_id = c.bigcommerce_order_id
        and p.product_key = c.product_key

    left join matched m
        on p.sales_invoice_key = m.sales_invoice_key
        and m.rn = 1

    left join group_rate g
        on p.sales_invoice_key = g.sales_invoice_key
        and g.rn = 1

    where p.line_discount_amount <> 0
      and m.sales_invoice_key is null
      and g.sales_invoice_key is null

),

bc_alloc as (

    -- pro rata to the BigCommerce amounts; the largest component takes the rounding remainder (bc_split), so the
    -- split always sums to the D365 line discount and the reconciliation gate holds
    select

          a.sales_invoice_key
        , a.line_discount_amount
        , a.store_code
        , a.discount_source_field
        , a.bc_discount_id
        , a.coupon_code
        , a.bc_discount_target
        , a.bc_discount_name
        , a.bc_coupon_id
        , {{ amount('a.line_discount_amount * a.bc_discount_amount / a.bc_pool_amount') }} as alloc_amount
        , row_number() over (partition by a.sales_invoice_key order by abs(a.bc_discount_amount) desc, a.discount_source_field) as size_rank
        , row_number() over (partition by a.sales_invoice_key order by a.bc_discount_target = 'order', a.discount_source_field) as stack_position

    from bc_candidate a

    where a.bc_pool_amount <> 0

),

bc_split as (

    select

          a.*
        , case when a.size_rank = 1
               then a.alloc_amount + (a.line_discount_amount - sum(a.alloc_amount) over (partition by a.sales_invoice_key))
               else a.alloc_amount
          end as discount_amount

    from bc_alloc a

),

components as (

    -- sequence 1: the line-level discount carried on CustInvoiceTrans (D365 exposes one net per-unit LINEDISC)
    select

          p.sales_invoice_key
        , 1 as discount_sequence
        , 'LINEDISC' as discount_source_field
        , case when pr.promotion_key is not null then 'TRADE_AGREEMENT' else 'LINE_DISCOUNT' end as discount_type  -- a line is contractual pricing only when it resolves to a promotion row
        , p.line_discount_amount as discount_amount
        , p.gross_sales_amount as base_amount_before_discount
        , m.agreement_recid
        , coalesce(m.agreement_disc_group, g.customer_disc_group) as agreement_disc_group
        , coalesce(pr.promotion_key, -1) as promotion_key
        , 'D365' as source_system
        , cast(null as string) as coupon_code
        , cast(null as string) as discount_reason
        , cast(null as string) as bc_promotion_id
        , cast(null as string) as bc_coupon_id
        , 'fact_sales_invoice + silver_d365_price_disc_table_sales' as record_source_table

    from new_line p

    left join matched m
        on p.sales_invoice_key = m.sales_invoice_key
        and m.rn = 1

    left join group_rate g
        on p.sales_invoice_key = g.sales_invoice_key
        and g.rn = 1

    left join promotion pr
        on pr.source_system = coalesce(m.promotion_source_system, g.promotion_source_system)
        and pr.source_promotion_id = coalesce(m.promotion_source_id, g.promotion_source_id)

    where p.line_discount_amount <> 0
      and p.sales_invoice_key not in (select s.sales_invoice_key from bc_split s)

    union all

    -- BigCommerce components of a line discount (EDW-33): coupons resolve to their DIM_PROMOTION coupon row,
    -- manual discounts to NO_PROMOTION, promotion-engine discounts to their observed-promotion row
    select

          s.sales_invoice_key
        , s.stack_position as discount_sequence
        , s.discount_source_field
        , case
            when s.coupon_code is not null then 'COUPON'
            when s.bc_discount_id = 'manual-discount' then 'MANUAL_OVERRIDE'
            when s.bc_discount_target = 'order' then 'HEADER_DISCOUNT'
            else 'LINE_DISCOUNT'
          end as discount_type
        , s.discount_amount
        , cast(null as decimal(38,6)) as base_amount_before_discount  -- set in based from the stack order
        , cast(null as bigint) as agreement_recid
        , cast(null as string) as agreement_disc_group
        , case
            when s.coupon_code is not null then coalesce(pr.promotion_key, -1)
            when s.bc_discount_id = 'manual-discount' then cast(0 as bigint)
            else coalesce(pp.promotion_key, -1)
          end as promotion_key
        , 'BigCommerce' as source_system
        , s.coupon_code
        , case when s.bc_discount_id = 'manual-discount' then s.bc_discount_name end as discount_reason
        , case when s.bc_discount_id rlike '^[0-9]+$' then s.bc_discount_id end as bc_promotion_id
        , cast(s.bc_coupon_id as string) as bc_coupon_id
        , 'fact_sales_invoice + silver_bigcommerce_order_product_discount' as record_source_table

    from bc_split s

    left join promotion pr
        on pr.source_system = 'BigCommerce'
        and pr.source_storefront_code = s.store_code
        and pr.source_promotion_id = cast(s.bc_coupon_id as string)

    left join promotion pp
        on pp.source_system = 'BigCommerce'
        and pp.source_storefront_code = s.store_code
        and pp.bc_promotion_id = s.bc_discount_id
        and s.coupon_code is null

    union all

    -- sequence 2: allocated header discount (ENDDISC is 0 on every D365 invoice today, so this branch is dormant)
    select

          p.sales_invoice_key
        , 2 as discount_sequence
        , 'ENDDISC' as discount_source_field
        , 'HEADER_DISCOUNT' as discount_type
        , p.header_discount_allocated as discount_amount
        , p.gross_sales_amount - p.line_discount_amount as base_amount_before_discount
        , cast(null as bigint) as agreement_recid
        , cast(null as string) as agreement_disc_group
        , cast(0 as bigint) as promotion_key
        , 'D365' as source_system
        , cast(null as string) as coupon_code
        , cast(null as string) as discount_reason
        , cast(null as string) as bc_promotion_id
        , cast(null as string) as bc_coupon_id
        , 'fact_sales_invoice' as record_source_table

    from new_line p

    where coalesce(p.header_discount_allocated, 0) <> 0

),

credit_link as (

    -- F4b Rule 2: a credit's original sale line, through the return line's INVENTTRANSIDRETURN, and the first
    -- invoice line of that sale line that carries a line discount
    select

          c.sales_invoice_key as credit_key
        , s.sales_invoice_key as sale_key

    from new_line c

    inner join {{ ref('silver_d365_cust_invoice_trans') }} ctr
        on c.d365_invoice_rec_id = ctr.RECID

    inner join {{ ref('silver_d365_sales_line') }} rl
        on ctr.INVENTTRANSID = rl.INVENTTRANSID

    inner join (

        select
              tr.INVENTTRANSID
            , i.sales_invoice_key
            , row_number() over (partition by tr.INVENTTRANSID order by i.invoice_date, i.d365_invoice_rec_id) as rn
        from {{ ref('fact_sales_invoice') }} i
        inner join {{ ref('silver_d365_cust_invoice_trans') }} tr
            on i.d365_invoice_rec_id = tr.RECID
        where i.line_discount_amount > 0

    ) s
        on nullif(rl.INVENTTRANSIDRETURN, '') = s.INVENTTRANSID
        and s.rn = 1

    where c.line_discount_amount < 0

),

sale_source as (

    -- the linked sale's line discount rows: as written in the table on the nightly merge (Rule 3 holds its shape),
    -- otherwise as classified in this run. A credit whose sale is in neither is classified on its own return order.
    {% if is_incremental() %}
    select

          t.sales_invoice_key as sale_key
        , t.discount_sequence
        , t.discount_source_field
        , t.discount_type
        , t.promotion_key
        , t.source_system
        , t.coupon_code
        , t.discount_reason
        , t.bc_promotion_id
        , t.bc_coupon_id
        , try_cast(t.d365_discount_id as bigint) as agreement_recid
        , t.d365_price_group as agreement_disc_group
        , t.discount_amount

    from {{ this }} t

    where t.sales_invoice_key in (select l.sale_key from credit_link l)
      and t.discount_source_field <> 'ENDDISC'

    union all
    {% endif %}

    select

          c.sales_invoice_key as sale_key
        , c.discount_sequence
        , c.discount_source_field
        , c.discount_type
        , c.promotion_key
        , c.source_system
        , c.coupon_code
        , c.discount_reason
        , c.bc_promotion_id
        , c.bc_coupon_id
        , c.agreement_recid
        , c.agreement_disc_group
        , c.discount_amount

    from components c

    where c.sales_invoice_key in (select l.sale_key from credit_link l)
      and c.discount_source_field <> 'ENDDISC'

),

credit_share as (

    select

          l.credit_key
        , s.*
        , sum(s.discount_amount) over (partition by l.credit_key) as sale_total

    from credit_link l

    inner join sale_source s
        on s.sale_key = l.sale_key

),

credit_alloc as (

    -- the credit's own line discount, split in the sale's proportions; the largest component takes the rounding (credit_split)
    select

          cs.credit_key as sales_invoice_key
        , cs.discount_sequence
        , cs.discount_source_field
        , cs.discount_type
        , cs.promotion_key
        , cs.source_system
        , cs.coupon_code
        , cs.discount_reason
        , cs.bc_promotion_id
        , cs.bc_coupon_id
        , cs.agreement_recid
        , cs.agreement_disc_group
        , p.line_discount_amount
        , {{ amount('p.line_discount_amount * cs.discount_amount / cs.sale_total') }} as alloc_amount
        , row_number() over (partition by cs.credit_key order by abs(cs.discount_amount) desc, cs.discount_source_field) as size_rank

    from credit_share cs

    inner join new_line p
        on p.sales_invoice_key = cs.credit_key

    where cs.sale_total <> 0

),

credit_split as (

    select

          a.*
        , case when a.size_rank = 1
               then a.alloc_amount + (a.line_discount_amount - sum(a.alloc_amount) over (partition by a.sales_invoice_key))
               else a.alloc_amount
          end as discount_amount

    from credit_alloc a

),

components_final as (

    -- a linked credit's line discount rows come from its sale (credit_split); its header discount row, if any, stays its own
    select c.*

    from components c

    left join (select distinct s.sales_invoice_key from credit_split s) x
        on c.sales_invoice_key = x.sales_invoice_key

    where x.sales_invoice_key is null
       or c.discount_source_field = 'ENDDISC'

    union all

    select

          s.sales_invoice_key
        , s.discount_sequence
        , s.discount_source_field
        , s.discount_type
        , s.discount_amount
        , cast(null as decimal(38,6)) as base_amount_before_discount  -- set in based from the stack order
        , s.agreement_recid
        , s.agreement_disc_group
        , s.promotion_key
        , s.source_system
        , s.coupon_code
        , s.discount_reason
        , s.bc_promotion_id
        , s.bc_coupon_id
        , 'fact_sales_invoice + original sale line (F4b Rule 2)' as record_source_table

    from credit_split s

),

based as (

    -- stack base (spec section 7): the first discount is taken off the gross line, each later one off what the earlier left
    select

          c.sales_invoice_key
        , c.discount_source_field
        , coalesce(
              c.base_amount_before_discount
            , p.gross_sales_amount - coalesce(sum(c.discount_amount) over (partition by c.sales_invoice_key order by c.discount_sequence rows between unbounded preceding and 1 preceding), 0)
          ) as base_amount_before_discount

    from components_final c

    inner join new_line p
        on c.sales_invoice_key = p.sales_invoice_key

),

final as (

    select

    -- Core ID
          {{ generate_surrogate_key(['p.d365_invoice_rec_id', 'c.discount_source_field', 'c.source_system']) }} as discount_line_key
        , p.invoice_id
        , p.invoice_line_number
        , c.discount_sequence
        , c.discount_source_field
        , c.source_system
        , p.d365_invoice_rec_id

    -- Lineage
        , p.order_id
        , p.order_line_number

    -- Parent FKs
        , c.sales_invoice_key
        , cast(null as bigint) as orders_returns_key  -- Source once available: needs the INVENTTRANSID order-line linkage (invoice spec Open Decision 12, Phase 2)
        , cast(null as bigint) as order_line_key  -- Source once available: same INVENTTRANSID linkage

    -- Dim FKs
        , p.invoice_date_key
        , p.order_date_key as application_date_key
        , p.product_key
        , p.customer_key
        , p.sales_channel_key
        , c.promotion_key
        , cast(null as bigint) as customer_segment_key  -- Phase 2 per spec

    -- Classification
        , c.discount_type
        , cast(null as string) as discount_subtype
        , c.discount_reason  -- spec 1.2: only on promotion_key = 0 rows (BigCommerce manual discounts)
        , count(*) over (partition by c.sales_invoice_key) > 1 as is_stacked_flag
        , c.discount_sequence as stack_position

    -- Amounts
        , {{ amount('c.discount_amount') }} as discount_amount
        , cast(case when b.base_amount_before_discount <> 0 then round(c.discount_amount / b.base_amount_before_discount, 4) end as decimal(9,4)) as discount_pct
        , {{ amount('case when p.invoiced_qty <> 0 then c.discount_amount / p.invoiced_qty end') }} as discount_per_unit
        , {{ amount('p.invoiced_qty') }} as quantity
        , {{ amount('b.base_amount_before_discount') }} as base_amount_before_discount

    -- Funding
        , cast(null as string) as funding_source  -- Source once available: F3 identification method for vendor-funded D365 rows is still open
        , cast(null as decimal(19,4)) as vendor_funded_amount  -- Phase 2 per spec
        , cast(null as decimal(19,4)) as revolution_funded_amount  -- Phase 2 per spec

    -- Promo Reference
        , c.coupon_code
        , p.transaction_currency_code as discount_currency_code
        , cast(null as decimal(19,8)) as fx_rate_to_usd  -- Phase 2 per spec
        , cast(null as decimal(19,4)) as discount_amount_usd  -- Phase 2 per spec

    -- Source Ref
        , cast(c.agreement_recid as string) as d365_discount_id  -- PriceDiscTable RECID of the matched agreement; NULL when unresolved
        , c.agreement_disc_group as d365_price_group
        , c.bc_promotion_id
        , c.bc_coupon_id

    -- Audit
        , c.record_source_table
        , current_timestamp() as etl_insert_datetime
        , current_timestamp() as etl_update_datetime
        , p.etl_source_modified_datetime
        , sha2(concat_ws('||', cast(p.d365_invoice_rec_id as string), c.discount_source_field, c.discount_type, cast(c.discount_amount as string), cast(c.promotion_key as string)), 256) as row_hash

    from components_final c

    inner join new_line p
        on c.sales_invoice_key = p.sales_invoice_key

    inner join based b
        on c.sales_invoice_key = b.sales_invoice_key
        and c.discount_source_field = b.discount_source_field

    {% if is_incremental() %}
    union all

    -- F4b Rule 3: a line already in the table is re-emitted as written. The merge refreshes only product_key
    -- (the Unknown Product self-heal) and etl_update_datetime; it never inserts a new key for an existing line.
    select

          e.discount_line_key
        , e.invoice_id
        , e.invoice_line_number
        , e.discount_sequence
        , e.discount_source_field
        , e.source_system
        , e.d365_invoice_rec_id
        , e.order_id
        , e.order_line_number
        , e.sales_invoice_key
        , e.orders_returns_key
        , e.order_line_key
        , e.invoice_date_key
        , e.application_date_key
        , p.product_key
        , e.customer_key
        , e.sales_channel_key
        , e.promotion_key
        , e.customer_segment_key
        , e.discount_type
        , e.discount_subtype
        , e.discount_reason
        , e.is_stacked_flag
        , e.stack_position
        , e.discount_amount
        , e.discount_pct
        , e.discount_per_unit
        , e.quantity
        , e.base_amount_before_discount
        , e.funding_source
        , e.vendor_funded_amount
        , e.revolution_funded_amount
        , e.coupon_code
        , e.discount_currency_code
        , e.fx_rate_to_usd
        , e.discount_amount_usd
        , e.d365_discount_id
        , e.d365_price_group
        , e.bc_promotion_id
        , e.bc_coupon_id
        , e.record_source_table
        , e.etl_insert_datetime
        , current_timestamp() as etl_update_datetime
        , e.etl_source_modified_datetime
        , e.row_hash

    from existing e

    inner join parent p
        on e.sales_invoice_key = p.sales_invoice_key
    {% endif %}

)

select * from final