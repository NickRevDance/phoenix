{{ config(materialized = 'view') }}

SELECT
    s.*
FROM
    {{ source('ga4_2d4', 'events') }} s
