{{ config(materialized = 'table') }}

SELECT
      b.id
    , b.created
    , b.updated
    , b.list_name
    , b._fivetran_synced
    , b._fivetran_deleted
FROM {{ ref('bronze_klaviyo_list') }} b
