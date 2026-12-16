{{ config(severity = 'warn') }}

-- EDW-217 (DIM_SALES_CHANNEL spec v1.3): Direct to Consumer is identified two ways, and they should agree.
-- The channel: D365 origin 2Die4-US resolves to DTC_US. The customer: DTC accounts carry the D365 account
-- prefix 2D4 (matched without regard to case). One row per order or invoice line where they disagree:
--   * a DTC_US line on an account that is not a 2D4 account, or
--   * a 2D4 account's line on any other channel (the Unknown channel included).
-- A row here is a process signal (for example a DTC order keyed under another origin), not a model defect.
-- The account is read from the customer's id, so the check does not depend on customer_type.

with dtc_channel as (

    select sc.sales_channel_key
    from {{ ref('dim_sales_channel') }} sc
    where sc.channel_code = 'DTC_US'

),

channel as (

    select sc.sales_channel_key, sc.channel_code
    from {{ ref('dim_sales_channel') }} sc

),

customer as (

    select
          c.customer_key
        , c.customer_id
        , coalesce(c.source_system = 'D365' and upper(c.customer_id) like '2D4%', false) as is_2d4_account
    from {{ ref('dim_customer') }} c
    where c.version_number = 1

),

lines as (

    select
          'fact_orders_returns'  as fact_name
        , f.orders_returns_key   as line_key
        , f.order_id             as document_id
        , f.order_date           as document_date
        , f.customer_key
        , f.sales_channel_key
    from {{ ref('fact_orders_returns') }} f

    union all

    select
          'fact_sales_invoice'   as fact_name
        , f.sales_invoice_key    as line_key
        , f.invoice_id           as document_id
        , f.invoice_date         as document_date
        , f.customer_key
        , f.sales_channel_key
    from {{ ref('fact_sales_invoice') }} f

)

select
      l.fact_name
    , l.line_key
    , l.document_id
    , l.document_date
    , cu.customer_id
    , ch.channel_code
    , case
        when d.sales_channel_key is not null then 'DTC_US line on an account that is not a 2D4 account'
        else '2D4 account on a channel other than DTC_US'
      end as exception_reason
from lines l
left join dtc_channel d
    on d.sales_channel_key = l.sales_channel_key
left join customer cu
    on cu.customer_key = l.customer_key
left join channel ch
    on ch.sales_channel_key = l.sales_channel_key
where (d.sales_channel_key is not null and not coalesce(cu.is_2d4_account, false))
   or (d.sales_channel_key is null and coalesce(cu.is_2d4_account, false))