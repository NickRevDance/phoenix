{{ config(materialized = 'view') }}

SELECT
    s.*
FROM
    {{ source('ga4_ca', 'events') }} s
