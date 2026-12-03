{{ config(materialized = 'view') }}

SELECT
    s.*
FROM
    {{ source('ga4_us', 'events') }} s
