{{ config(materialized = 'table') }}

{% set cols = [
      '_fivetran_synced',
      'id',
      'code',
      'name',
      'type',
      'amount',
      'min_purchase',
      'enabled',
      'expires',
      'max_uses',
      'max_uses_per_customer',
      'num_uses',
      'date_created',
      '_fivetran_deleted'
] %}

WITH u AS (
    {{ union_bigcommerce_stores('coupon', cols, true) }}
)

SELECT
      u.store_code
    , u._fivetran_synced
    , u.id
    , TRIM(u.code) AS code
    , NULLIF(TRIM(u.name), '') AS name
    , u.type
    , TRY_CAST(u.amount AS DECIMAL(19,4)) AS amount
    , TRY_CAST(u.min_purchase AS DECIMAL(19,4)) AS min_purchase
    , u.enabled
    , u.max_uses
    , u.max_uses_per_customer
    , u.num_uses
    , u.date_created
    , CAST(from_utc_timestamp(u.date_created, st.timezone_name) AS DATE) AS created_date
    , CAST(from_utc_timestamp(TRY_TO_TIMESTAMP(SUBSTR(NULLIF(TRIM(u.expires), ''), 6), 'dd MMM yyyy HH:mm:ss Z'), st.timezone_name) AS DATE) AS expires_date
FROM u
LEFT JOIN {{ ref('silver_bigcommerce_store') }} st
    ON st.store_code = u.store_code
