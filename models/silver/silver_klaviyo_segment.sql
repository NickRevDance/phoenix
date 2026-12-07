{{ config(materialized = 'table') }}

SELECT
      b.id
    , b.name
    , b.definition
    , b.created
    , b.updated
    , b._fivetran_synced
    , b._fivetran_deleted
FROM {{ ref('bronze_klaviyo_segment') }} b
