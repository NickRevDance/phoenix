{{ config(
    materialized = 'incremental',
    unique_key = 'inventory_snapshot_key',
    incremental_strategy = 'merge',
    full_refresh = false,
    on_schema_change = 'append_new_columns',
    pre_hook = [
        "{% if is_incremental() and var('recapture_inventory_snapshot', false) %}delete from {{ this }} where snapshot_date = current_date() and record_source_table = {{ inventory_snapshot_branch_label('native') }} and to_date(from_utc_timestamp(current_timestamp(), 'America/Chicago')) = current_date(){% endif %}"
    ],
    post_hook = [
        "update {{ this }} set product_key = '-1', etl_update_datetime = current_timestamp() where product_key is null"
    ]
) }}

{#- Capture: Prod Daily passes capture_inventory_snapshot and writes the day once, only before 6 PM Central
    (after that current_date() is already the next UTC day). Every other run leaves the day alone.
    Recovery (Ad Hoc Prod Commands, before 5 PM MT):
      missing day:       dbt build -s fact_inventory_snapshot_daily+ --vars '{capture_inventory_snapshot: true}'
      replace a bad day: dbt build -s fact_inventory_snapshot_daily+ --vars '{recapture_inventory_snapshot: true}'
    Never full-refresh (full_refresh = false): the native branch only produces today, so history cannot be
    rebuilt. Past days are corrected in place (MERGE / INSERT / DELETE) with a backup clone first. -#}
{%- set capture_today = var('capture_inventory_snapshot', false) or var('recapture_inventory_snapshot', false) -%}
{%- set recapture_today = var('recapture_inventory_snapshot', false) -%}

-- FACT_INVENTORY_SNAPSHOT_DAILY (Inventory Gold Layer spec v2.6, Section 2)
-- Grain: snapshot_date x item x size x colour x site x warehouse x inventory status.
-- Native rows: InventSum + InventDim, stamped current_date(). Backfill rows (first build only): legacy
-- f_KPI_InventoryValue before inventory_snapshot_native_start_date(). record_source_table names the branch.
-- Value basis: D365 moving average cost on valued_qty, matching the D365 Inventory value report and the GL.
-- standard_cost_* is the trade agreement purchase price, kept for analysis only.
-- Size and colour are upper-cased throughout: D365 compares codes case-insensitively.
-- New columns reach prod through on_schema_change = append_new_columns.

with on_hand_raw as (

    select

          ItemID
        , upper(INVENTSIZEID)  as INVENTSIZEID
        , upper(INVENTCOLORID) as INVENTCOLORID
        , INVENTLOCATIONID
        , inventsiteid
        , InventDimID
        , PHYSICALINVENT
        , RESERVPHYSICAL
        , AVAILPHYSICAL

    from {{ ref('silver_d365_inventory_sum') }}

),

inventory_dim as (

    select

          InventDimID
        , coalesce(nullif(INVENTSTATUSID, ''), 'UNKNOWN') as inventory_status_code  -- blank status -> UNKNOWN member
        , upper(INVENTSIZEID)  as INVENTSIZEID
        , upper(INVENTCOLORID) as INVENTCOLORID
        , INVENTLOCATIONID
        , inventsiteid

    from {{ ref('silver_d365_inventory_dim') }}

),

on_hand_with_status as (

    select

          r.ItemID
        , r.INVENTSIZEID
        , r.INVENTCOLORID
        , r.INVENTLOCATIONID
        , r.inventsiteid
        , d.inventory_status_code
        , r.PHYSICALINVENT
        , r.RESERVPHYSICAL
        , r.AVAILPHYSICAL

    from on_hand_raw r
    left join inventory_dim d
        on r.InventDimID = d.InventDimID

),

on_hand_agg as (

    select

          ItemID
        , INVENTSIZEID
        , INVENTCOLORID
        , INVENTLOCATIONID
        , inventsiteid
        , inventory_status_code
        , sum(PHYSICALINVENT)  as on_hand_qty
        , sum(RESERVPHYSICAL)  as reserved_qty
        , sum(AVAILPHYSICAL)   as available_qty
        , current_date()       as snapshot_date

    from on_hand_with_status
    -- non-merchandise service items are not inventory positions (list in dbt_project.yml vars)
    where ItemID not in ({{ "'" ~ var('inventory_non_merchandise_items') | join("','") ~ "'" }})
      and ItemID not like 'CAT-%'
    group by 1, 2, 3, 4, 5, 6

),

product_barcode as (

    -- variant (item + size + colour) -> UPC via the item barcode table -> DIM_PRODUCT (product_key = md5(UPC))
    select

          b.ITEMID
        , d.INVENTSIZEID
        , d.INVENTCOLORID
        , min(b.ITEMBARCODE) as upc

    from {{ ref('silver_d365_item_barcode') }} b
    inner join inventory_dim d
        on b.INVENTDIMID = d.InventDimID
    group by 1, 2, 3

),

product as (

    select

          product_key
        , upc
        , sku
        , style_number
        , erp_status
        , plm_status
        , Vintage
        , debut_date

    from {{ ref('dim_product') }}
    where is_current_row = 1  -- not version_number = 1, which keeps serving rows invalidated by hard_deletes

),

warehouse as (

    select

          warehouse_key
        , warehouse_id
        , d365_site_id

    from {{ ref('dim_warehouse') }}
    where version_number = 1  -- fact key resolution uses the latest version

),

inventory_status as (

    select

          inventory_status_code
        , availability_class

    from {{ ref('ref_inventory_status') }}
    where is_current_row = 1

),

product_cost as (

    select

          product_id
        , standard_cost_unit
        , cost_currency_code

    from {{ ref('fact_product_cost') }}
    where is_current = true
      and cost_type = 'STANDARD'  -- the cost fact has a row per cost_type and effective date; unfiltered, it fans out the merge

),

product_cost_landed as (

    -- one cost row per product_key even if is_current on the cost fact breaks
    select

          product_id
        , landed_cost_unit

    from (
        select

              product_id
            , landed_cost_unit
            , row_number() over (
                partition by product_id
                order by effective_date desc, etl_insert_datetime desc
              ) as landed_cost_rank

        from {{ ref('fact_product_cost') }}
        where is_current = true
          and cost_type = 'LANDED'
    )
    where landed_cost_rank = 1

),

open_po_agg as (

    -- on_order_qty: open purchase lines (PURCHSTATUS = 1, backorder)
    select

          p.ITEMID
        , d.INVENTSIZEID
        , d.INVENTCOLORID
        , d.INVENTLOCATIONID
        , d.inventsiteid
        , sum(p.REMAINPURCHPHYSICAL) as on_order_qty

    from {{ ref('silver_d365_purch_line') }} p
    left join inventory_dim d
        on p.INVENTDIMID = d.InventDimID
    group by 1, 2, 3, 4, 5

),

goods_in_transit_agg as (

    -- in_transit_inbound_qty: vendor PO goods in transit, not yet received
    select

          g.ITEMID
        , d.INVENTSIZEID
        , d.INVENTCOLORID
        , d.INVENTLOCATIONID
        , d.inventsiteid
        , sum(g.REMAINQTY) as in_transit_inbound_qty

    from {{ ref('silver_d365_itm_goods_in_transit_order') }} g
    left join inventory_dim d
        on g.INVENTDIMID = d.InventDimID
    where g.STATUS = 1  -- silver also carries received rows
    group by 1, 2, 3, 4, 5

),

transfer_in_transit_agg as (

    -- in_transit_transfer_qty: open transfer lines on the destination warehouse leg
    select

          t.ITEMID
        , d.INVENTSIZEID
        , d.INVENTCOLORID
        , d.INVENTLOCATIONID
        , d.inventsiteid
        , sum(t.QTYSHIPPED - t.QTYRECEIVED) as in_transit_transfer_qty

    from {{ ref('silver_d365_inventory_transfer_line') }} t
    left join inventory_dim d
        on t.INVENTDIMIDTO_RU = d.InventDimID
    group by 1, 2, 3, 4, 5

),

valued_status as (

    -- valued legs, as in D365 inventory value: financial (purchased / sold = 1) at COSTAMOUNTPOSTED + COSTAMOUNTADJUSTMENT,
    -- physical (received / deducted = 2) at COSTAMOUNTPHYSICAL; registered / picked (3) carry no cost. Snapshot grain.
    select

          t.ITEMID
        , d.INVENTSIZEID
        , d.INVENTCOLORID
        , d.INVENTLOCATIONID
        , d.inventsiteid
        , d.inventory_status_code
        , sum(case
                when t.STATUSRECEIPT = 1 or t.STATUSISSUE = 1 then t.COSTAMOUNTPOSTED + t.COSTAMOUNTADJUSTMENT
                when t.STATUSRECEIPT = 2 or t.STATUSISSUE = 2 then t.COSTAMOUNTPHYSICAL
                else 0
              end) as valued_value
        , sum(t.QTY) as valued_qty

    from {{ ref('silver_d365_inventory_trans') }} t
    inner join inventory_dim d
        on t.INVENTDIMID = d.InventDimID
    where (t.STATUSRECEIPT in (1, 2) or t.STATUSISSUE in (1, 2))
      and coalesce(t.is_deleted, 0) = 0  -- legs deleted in D365 are not counted
    group by 1, 2, 3, 4, 5, 6

),

moving_avg_cost as (

    -- moving average unit cost = value / quantity at the D365 financial grain (item, site, warehouse, colour, size);
    -- inventory status and WMS location are not financial dimensions
    select

          ITEMID
        , INVENTSIZEID
        , INVENTCOLORID
        , INVENTLOCATIONID
        , inventsiteid
        , sum(valued_value) as moving_avg_value
        , sum(valued_qty)   as moving_avg_qty

    from valued_status
    group by 1, 2, 3, 4, 5

),

item_coverage as (

    -- safety stock from the reflection feed, item + site + location grain
    select

          c.upc
        , c.warehouse_id
        , c.inventory_site_id
        , c.safety_stock_qty

    from {{ ref('silver_reflection_item_coverage') }} c

),

snapshot_date_dim as (

    select

          date_key
        , Date

    from {{ ref('dim_date') }}

),

product_price as (

    -- current USD list price per product_key
    select

          product_key
        , list_price_usd

    from {{ ref('v_product_price_current') }}

),

last_sale_agg as (

    -- current-state max, so native branch only
    select

          product_key
        , warehouse_key
        , cast(max(invoice_date) as date) as last_sale_date

    from {{ ref('fact_sales_invoice') }}
    where not coalesce(is_return_flag, false)
    group by 1, 2

),

joined as (

    select

          oh.*
        , pr.product_key
        , coalesce(pr.upc, pb.upc)              as upc  -- barcode UPC kept even when DIM_PRODUCT lacks it
        , pr.sku
        , wh.warehouse_key
        , wh.warehouse_id
        , coalesce(st.availability_class, 'UNKNOWN') as availability_status_primary
        , pc.standard_cost_unit
        , pc.cost_currency_code
        , pcl.landed_cost_unit
        , case
            when mac.moving_avg_qty > 0 and mac.moving_avg_value > 0
                then mac.moving_avg_value / mac.moving_avg_qty
          end as moving_avg_cost_unit_raw  -- NULL where the grain has no positive value or quantity
        , coalesce(vs.valued_qty, 0) as valued_qty  -- status row quantity in D365 value; 0 where no status 1 or 2 legs
        , case
            when mac.moving_avg_qty > 0 and mac.moving_avg_value > 0
                then coalesce(vs.valued_qty, 0) * (mac.moving_avg_value / mac.moving_avg_qty)  -- unrounded unit cost
            when mac.moving_avg_value <> 0
             and row_number() over (
                    partition by oh.ItemID, oh.INVENTSIZEID, oh.INVENTCOLORID, oh.INVENTLOCATIONID, oh.inventsiteid
                    order by coalesce(vs.valued_qty, 0)
                           , case when coalesce(st.availability_class, 'UNKNOWN') = 'AVAILABLE' then 0 else 1 end
                           , oh.inventory_status_code
                 ) = 1
                then mac.moving_avg_value
                -- no positive value or quantity at the grain: the D365 amount of the grain on one row
                -- (most negative valued_qty, then AVAILABLE, then status code), never qty x unit or per status row
          end as moving_avg_cost_amount_raw  -- NULL only where D365 carries no amount
        , opo.on_order_qty
        , git.in_transit_inbound_qty
        , tit.in_transit_transfer_qty
        , dd.date_key as snapshot_date_key
        , pp.list_price_usd
        , ls.last_sale_date
        , cov.safety_stock_qty

        -- supply quantities are item + warehouse level: only the rank-1 status row (AVAILABLE first) carries them
        , row_number() over (
            partition by oh.ItemID, oh.INVENTSIZEID, oh.INVENTCOLORID, oh.INVENTLOCATIONID, oh.inventsiteid
            order by case when coalesce(st.availability_class, 'UNKNOWN') = 'AVAILABLE' then 0 else 1 end, oh.inventory_status_code
          ) as item_warehouse_supply_rank

        -- lifecycle_status_code: CLEARANCE -> NEW (debut in last 365 days) -> CORE; NULL when the product join misses
        , case
            when pr.product_key is null then null
            when pr.erp_status = 'Sell_to_0' then 'CLEARANCE'
            when pr.plm_status = 'Dropped' and oh.on_hand_qty > 0 then 'CLEARANCE'
            when pr.debut_date is not null
                and pr.debut_date >= date_add(oh.snapshot_date, -365)
                and pr.debut_date <= oh.snapshot_date then 'NEW'
            when pr.erp_status is null and pr.plm_status is null and pr.debut_date is null then null
            else 'CORE'
          end as lifecycle_status_code

    from on_hand_agg oh
    -- variant -> UPC -> DIM_PRODUCT current row
    left join product_barcode pb
        on oh.ItemID = pb.ITEMID
        and oh.INVENTSIZEID = pb.INVENTSIZEID
        and oh.INVENTCOLORID = pb.INVENTCOLORID
    left join product pr
        on pb.upc = pr.upc
    left join warehouse wh
        on oh.INVENTLOCATIONID = wh.warehouse_id
        and oh.inventsiteid = wh.d365_site_id
    left join inventory_status st
        on oh.inventory_status_code = st.inventory_status_code
    -- join on product_id: product_key on the cost fact is one arbitrary UPC per item
    left join product_cost pc
        on oh.ItemID = pc.product_id
    left join product_cost_landed pcl
        on oh.ItemID = pcl.product_id
    -- null-safe so a blank or NULL size or colour still matches
    left join moving_avg_cost mac
        on oh.ItemID = mac.ITEMID
        and oh.INVENTSIZEID <=> mac.INVENTSIZEID
        and oh.INVENTCOLORID <=> mac.INVENTCOLORID
        and oh.INVENTLOCATIONID <=> mac.INVENTLOCATIONID
        and oh.inventsiteid <=> mac.inventsiteid
    -- valued quantity at the grain of the row, status included
    left join valued_status vs
        on oh.ItemID = vs.ITEMID
        and oh.INVENTSIZEID <=> vs.INVENTSIZEID
        and oh.INVENTCOLORID <=> vs.INVENTCOLORID
        and oh.INVENTLOCATIONID <=> vs.INVENTLOCATIONID
        and oh.inventsiteid <=> vs.inventsiteid
        and oh.inventory_status_code <=> vs.inventory_status_code
    -- size and colour arrive upper-cased, so these joins are case-insensitive
    left join open_po_agg opo
        on oh.ItemID = opo.ITEMID
        and oh.INVENTSIZEID = opo.INVENTSIZEID
        and oh.INVENTCOLORID = opo.INVENTCOLORID
        and oh.INVENTLOCATIONID = opo.INVENTLOCATIONID
        and oh.inventsiteid = opo.inventsiteid
    left join goods_in_transit_agg git
        on oh.ItemID = git.ITEMID
        and oh.INVENTSIZEID = git.INVENTSIZEID
        and oh.INVENTCOLORID = git.INVENTCOLORID
        and oh.INVENTLOCATIONID = git.INVENTLOCATIONID
        and oh.inventsiteid = git.inventsiteid
    left join transfer_in_transit_agg tit
        on oh.ItemID = tit.ITEMID
        and oh.INVENTSIZEID = tit.INVENTSIZEID
        and oh.INVENTCOLORID = tit.INVENTCOLORID
        and oh.INVENTLOCATIONID = tit.INVENTLOCATIONID
        and oh.inventsiteid = tit.inventsiteid
    left join snapshot_date_dim dd
        on dd.Date = oh.snapshot_date
    left join product_price pp
        on pr.product_key = pp.product_key
    left join last_sale_agg ls
        on pr.product_key = ls.product_key
        and wh.warehouse_key = ls.warehouse_key
    left join item_coverage cov
        on coalesce(pr.upc, pb.upc) = cov.upc
        and oh.INVENTLOCATIONID = cov.warehouse_id
        and oh.inventsiteid = cov.inventory_site_id

),

{% if not is_incremental() %}
backfill_raw as (

    select

          UPC
        , WarehouseId
        , coalesce(nullif(InventoryStatus, ''), 'UNKNOWN') as inventory_status_code  -- blank status -> UNKNOWN, same rule as the native branch
        , InventoryQuantity
        , InventoryAmount
        , UnitCost
        , SnapshotDate

    from {{ ref('silver_kpi_inventory_value') }}
    where SnapshotDate >= '2024-06-30'
      and SnapshotDate < {{ inventory_snapshot_native_start_date() }}  -- fixed seam, never a runtime bound

),

backfill_joined as (

    select

          b.*
        , pr.product_key
        , pr.style_number
        , pr.sku
        , wh.warehouse_key
        , wh.d365_site_id
        , coalesce(st.availability_class, 'UNKNOWN') as availability_status_primary
        , pc.cost_currency_code
        , dd.date_key as snapshot_date_key

        -- lifecycle_status_code: same rule as the native branch, on the backfill quantity
        , case
            when pr.product_key is null then null
            when pr.erp_status = 'Sell_to_0' then 'CLEARANCE'
            when pr.plm_status = 'Dropped' and b.InventoryQuantity > 0 then 'CLEARANCE'
            when pr.debut_date is not null
                and pr.debut_date >= date_add(b.SnapshotDate, -365)
                and pr.debut_date <= b.SnapshotDate then 'NEW'
            when pr.erp_status is null and pr.plm_status is null and pr.debut_date is null then null
            else 'CORE'
          end as lifecycle_status_code

    from backfill_raw b
    left join product pr
        on b.UPC = pr.upc
    left join warehouse wh
        on b.WarehouseId = wh.warehouse_id
    left join inventory_status st
        on b.inventory_status_code = st.inventory_status_code
    -- join on product_id (cost fact is item grain)
    left join product_cost pc
        on pr.style_number = pc.product_id
    left join snapshot_date_dim dd
        on dd.Date = b.SnapshotDate

),
{% endif %}

final as (

    select

    -- Core ID
          xxhash64(j.snapshot_date, j.ItemID, j.INVENTSIZEID, j.INVENTCOLORID, j.INVENTLOCATIONID, coalesce(j.inventsiteid, ''), coalesce(j.inventory_status_code, '')) as inventory_snapshot_key  -- history is never re-keyed
        , j.snapshot_date_key
        , j.snapshot_date
        , coalesce(j.product_key, '-1')         as product_key  -- unresolved product -> unknown member, never NULL (post-hook fixes history)
        , j.ItemID                              as product_id
        , j.upc
        , j.sku
        , j.warehouse_key
        , j.warehouse_id
        , j.inventory_status_code
        , 'D365'                                as source_system

    -- Quantities
        , j.on_hand_qty
        , cast(j.valued_qty as decimal(18,4))   as valued_qty  -- quantity in D365 value (status 1 and 2 legs)
        , j.available_qty  -- InventSum.AVAILPHYSICAL, D365 computed
        , j.reserved_qty
        , cast(null as decimal(18,4)) as allocated_qty  -- not sourced
        , cast(null as decimal(18,4)) as damaged_qty  -- not sourced
        , cast(null as decimal(18,4)) as hold_qty  -- carried by inventory_status_code
        , case when j.item_warehouse_supply_rank = 1 then coalesce(j.in_transit_inbound_qty, 0) else 0 end as in_transit_inbound_qty  -- rank-1 status row only
        , case when j.item_warehouse_supply_rank = 1 then coalesce(j.in_transit_transfer_qty, 0) else 0 end as in_transit_transfer_qty  -- rank-1 status row only
        , case when j.item_warehouse_supply_rank = 1 then coalesce(j.on_order_qty, 0) else 0 end as on_order_qty  -- rank-1 status row only
        , cast(null as decimal(18,4)) as reorder_point_qty  -- not maintained in D365 (I2c)
        , case when j.item_warehouse_supply_rank = 1 then cast(j.safety_stock_qty as decimal(18,4)) end as safety_stock_qty  -- rank-1 status row; NULL where no coverage is maintained
        , cast(null as decimal(18,4)) as backorder_qty  -- not sourced
        , cast(null as string) as qty_uom  -- not sourced

    -- Costs
        , j.standard_cost_unit
        , j.on_hand_qty * j.standard_cost_unit  as standard_cost_amount
        , j.landed_cost_unit  -- NULL where the cost fact has no LANDED row
        , j.on_hand_qty * j.landed_cost_unit as landed_cost_amount
        , (j.on_hand_qty * j.landed_cost_unit) - (j.on_hand_qty * j.standard_cost_unit) as cost_variance_amount  -- landed - standard
        , cast(j.on_hand_qty * j.list_price_usd as decimal(19,4)) as retail_value_amount  -- NULL where the variant has no current USD list price
        , j.available_qty * j.standard_cost_unit as available_cost_amount
        , cast(null as decimal(19,4)) as damaged_cost_amount
        , cast(j.moving_avg_cost_unit_raw as decimal(19,4)) as moving_avg_cost_unit  -- D365 moving average cost, the valuation basis
        , cast(j.moving_avg_cost_amount_raw as decimal(19,4)) as moving_avg_cost_amount  -- valued_qty x unit cost; D365 own amount where the unit cost is NULL
        , j.cost_currency_code

    -- Status
        , j.lifecycle_status_code
        , j.availability_status_primary
        , j.inventsiteid                        as inventory_site_id

    -- Aging
        , cast(null as date) as first_receipt_date  -- not sourced
        , cast(null as date) as last_receipt_date  -- not sourced
        , cast(null as int) as days_on_hand_age  -- not sourced
        , cast(null as string) as age_bucket  -- not sourced
        , j.last_sale_date  -- NULL where never sold from this warehouse

    -- Audit
        , {{ inventory_snapshot_branch_label('native') }} as record_source_table
        , current_timestamp()                   as etl_insert_datetime
        , current_timestamp()                   as etl_update_datetime
        , sha2(
            concat_ws('||',
                coalesce(cast(j.on_hand_qty as string), ''),
                coalesce(cast(j.reserved_qty as string), ''),
                coalesce(cast(j.available_qty as string), ''),
                coalesce(j.inventory_status_code, '')
            ), 256
          )                                      as row_hash

    from joined j
    -- a native row is a position only if some quantity, value or amount is non-zero
    -- (InventSum keeps every combination ever touched; supply-only positions are kept)
    where not (
            coalesce(j.on_hand_qty, 0) = 0
        and coalesce(j.valued_qty, 0) = 0
        and coalesce(j.moving_avg_cost_amount_raw, 0) = 0
        and coalesce(j.reserved_qty, 0) = 0
        and coalesce(j.available_qty, 0) = 0
        and coalesce(case when j.item_warehouse_supply_rank = 1 then j.on_order_qty end, 0) = 0
        and coalesce(case when j.item_warehouse_supply_rank = 1 then j.in_transit_inbound_qty end, 0) = 0
        and coalesce(case when j.item_warehouse_supply_rank = 1 then j.in_transit_transfer_qty end, 0) = 0
    )
    {% if is_incremental() %}
    and {{ 'true' if capture_today else 'false' }}  -- only the capturing run writes today
    -- after 6 PM Central current_date() is already the next UTC day
    and to_date(from_utc_timestamp(current_timestamp(), 'America/Chicago')) = current_date()
    {% if not recapture_today %}
    and not exists (
        select 1
        from {{ this }} t
        where t.snapshot_date = current_date()
          and t.record_source_table = {{ inventory_snapshot_branch_label('native') }}
    )
    {% endif %}
    {% endif %}

    {% if not is_incremental() %}
    union all

    select

    -- Core ID
          xxhash64(b.SnapshotDate, b.UPC, b.WarehouseId, coalesce(b.inventory_status_code, '')) as inventory_snapshot_key
        , b.snapshot_date_key
        , b.SnapshotDate                        as snapshot_date
        , coalesce(b.product_key, '-1')         as product_key  -- same rule as the native branch
        , b.style_number                        as product_id
        , b.UPC                                 as upc
        , b.sku
        , b.warehouse_key
        , b.WarehouseId                         as warehouse_id
        , b.inventory_status_code
        , 'D365'                                as source_system

    -- Quantities
        , b.InventoryQuantity                   as on_hand_qty
        , cast(b.InventoryQuantity as decimal(18,4)) as valued_qty  -- the report quantity is its valued quantity
        , cast(null as decimal(18,4)) as available_qty  -- not in the legacy report
        , cast(null as decimal(18,4)) as reserved_qty  -- not in the legacy report
        , cast(null as decimal(18,4)) as allocated_qty  -- not sourced
        , cast(null as decimal(18,4)) as damaged_qty  -- not sourced
        , cast(null as decimal(18,4)) as hold_qty  -- carried by inventory_status_code
        , cast(null as decimal(18,4)) as in_transit_inbound_qty  -- current state only, no history to backfill
        , cast(null as decimal(18,4)) as in_transit_transfer_qty  -- current state only, no history to backfill
        , cast(null as decimal(18,4)) as on_order_qty  -- current state only, no history to backfill
        , cast(null as decimal(18,4)) as reorder_point_qty  -- not maintained in D365 (I2c)
        , cast(null as decimal(18,4)) as safety_stock_qty  -- never backfilled (I2d)
        , cast(null as decimal(18,4)) as backorder_qty  -- not sourced
        , cast(null as string) as qty_uom  -- not sourced

    -- Costs
        , b.UnitCost                             as standard_cost_unit  -- legacy report unit cost
        , b.InventoryAmount                      as standard_cost_amount  -- legacy report amount, not recomputed
        , cast(null as decimal(19,4)) as landed_cost_unit  -- no history to backfill
        , cast(null as decimal(19,4)) as landed_cost_amount
        , cast(null as decimal(19,4)) as cost_variance_amount
        , cast(null as decimal(19,4)) as retail_value_amount  -- native branch only
        , cast(null as decimal(19,4)) as available_cost_amount
        , cast(null as decimal(19,4)) as damaged_cost_amount
        , cast(null as decimal(19,4)) as moving_avg_cost_unit  -- filled in place, never by rebuilding
        , cast(null as decimal(19,4)) as moving_avg_cost_amount  -- filled in place, never by rebuilding
        , b.cost_currency_code

    -- Status
        , b.lifecycle_status_code
        , b.availability_status_primary
        , b.d365_site_id                        as inventory_site_id

    -- Aging
        , cast(null as date) as first_receipt_date  -- not sourced
        , cast(null as date) as last_receipt_date  -- not sourced
        , cast(null as int) as days_on_hand_age  -- not sourced
        , cast(null as string) as age_bucket  -- not sourced
        , cast(null as date) as last_sale_date  -- native branch only

    -- Audit
        , {{ inventory_snapshot_branch_label('backfill') }} as record_source_table
        , current_timestamp()                   as etl_insert_datetime
        , current_timestamp()                   as etl_update_datetime
        , sha2(
            concat_ws('||',
                coalesce(cast(b.InventoryQuantity as string), ''),
                '',
                '',
                coalesce(b.inventory_status_code, '')
            ), 256
          )                                      as row_hash

    from backfill_joined b
    {% endif %}

)

select * from final