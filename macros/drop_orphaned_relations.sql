{% macro drop_orphaned_relations(dry_run=true, archive_schema=none) %}
{#
  Finds tables/views in schemas this project writes to that no longer match any
  current model, snapshot, or seed, moves them to an archive schema, then drops
  the originals. Archived copies are removed later by purge_archived_relations.

  Usage:
    dbt run-operation drop_orphaned_relations                            -- dry run, logs only
    dbt run-operation drop_orphaned_relations --args '{dry_run: false}'  -- archive + drop

  Archive schema defaults to <target.schema>_archive in the same catalog
  (prod_archive in prod). Every action is written to <archive schema>.archive_log.
    - Tables (managed, external): DEEP CLONE into the archive as
      <schema>__<name>__<yyyymmddhhmmss>, row counts compared, original dropped
      only if they match.
    - Views: no data to keep, so the definition is written to archive_log and
      the view is dropped.
    - Shallow clones: skipped and logged. They hold no data of their own (their files
      belong to the table they were cloned from, often in another catalog), so
      review and drop them by hand.
    - Streaming tables / materialized views: skipped (owned by their pipeline).

  Restore: create table <db>.<schema>.<name> deep clone <db>.<archive schema>.<archived name>

  Scope comes from graph.nodes, so only schemas this project's models/snapshots/
  seeds write to are scanned. Source identifiers are excluded from the candidates.
  Run manually, not from on-run-end, so a branch missing a model can't trigger it.
#}
{% if not execute %}
  {{ return(none) }}
{% endif %}

{% set archive_schema = archive_schema or (target.schema ~ '_archive') %}
{% set stamp = run_started_at.strftime('%Y%m%d%H%M%S') %}
{% set table_types = ['MANAGED', 'EXTERNAL'] %}
{% set shallow_clone_types = ['MANAGED_SHALLOW_CLONE', 'EXTERNAL_SHALLOW_CLONE'] %}

{% set known_relations = [] %}
{% set target_db_schemas = [] %}
{% for node in graph.nodes.values()
     | selectattr("resource_type", "in", ["model", "snapshot", "seed"]) %}
  {% do known_relations.append(node.schema ~ '.' ~ (node.alias or node.name)) %}
  {% if node.schema != archive_schema %}
    {% do target_db_schemas.append(node.database ~ '.' ~ node.schema) %}
  {% endif %}
{% endfor %}
{% for src in graph.sources.values() %}
  {% do known_relations.append(src.schema ~ '.' ~ src.identifier) %}
{% endfor %}
{% set known_relations = known_relations | unique | list %}
{% set target_db_schemas = target_db_schemas | unique | list %}

{% set orphans = [] %}
{% for db_schema in target_db_schemas %}
  {% set database = db_schema.split('.')[0] %}
  {% set schema = db_schema.split('.')[1] %}
  {% set query %}
    select t.table_schema, t.table_name, t.table_type
    from {{ database }}.information_schema.tables as t
    where t.table_schema = '{{ schema }}'
  {% endset %}
  {% set results = run_query(query) %}
  {% for row in results.rows %}
    {% set full_name = row['table_schema'] ~ '.' ~ row['table_name'] %}
    {% if full_name not in known_relations %}
      {% do orphans.append({
        'database': database,
        'schema': row['table_schema'],
        'name': row['table_name'],
        'type': row['table_type']
      }) %}
    {% endif %}
  {% endfor %}
{% endfor %}

{% if orphans | length == 0 %}
  {{ log("No orphaned relations found.", info=true) }}
  {{ return(none) }}
{% endif %}

{{ log(orphans | length ~ " orphaned relation(s) found. Archive schema: " ~ archive_schema, info=true) }}

{% if not dry_run %}
  {% for database in orphans | map(attribute='database') | unique %}
    {% do run_query("create schema if not exists `" ~ database ~ "`.`" ~ archive_schema ~ "`") %}
    {% do run_query(_archive_log_ddl(database, archive_schema)) %}
  {% endfor %}
{% endif %}

{% for rel in orphans %}
  {% set source_ref = '`' ~ rel['database'] ~ '`.`' ~ rel['schema'] ~ '`.`' ~ rel['name'] ~ '`' %}
  {% set source_name = rel['database'] ~ '.' ~ rel['schema'] ~ '.' ~ rel['name'] %}
  {% set log_ref = '`' ~ rel['database'] ~ '`.`' ~ archive_schema ~ '`.archive_log' %}

  {% if rel['type'] in table_types %}
    {% set archive_name = rel['schema'] ~ '__' ~ rel['name'] ~ '__' ~ stamp %}
    {% set archive_ref = '`' ~ rel['database'] ~ '`.`' ~ archive_schema ~ '`.`' ~ archive_name ~ '`' %}
    {% if dry_run %}
      {{ log("  [DRY RUN] would archive table " ~ source_name ~ " -> " ~ archive_schema ~ "." ~ archive_name ~ ", then drop it", info=true) }}
    {% else %}
      {{ log("  archiving table " ~ source_name ~ " -> " ~ archive_schema ~ "." ~ archive_name, info=true) }}
      {% do run_query(
        "create table " ~ archive_ref ~ " deep clone " ~ source_ref
        ~ " tblproperties ('phoenix.archived_from' = '" ~ source_name ~ "', 'phoenix.archived_at' = '" ~ stamp ~ "')"
      ) %}
      {% set source_rows = run_query("select count(*) from " ~ source_ref).rows[0][0] %}
      {% set archive_rows = run_query("select count(*) from " ~ archive_ref).rows[0][0] %}
      {% if source_rows == archive_rows %}
        {% do run_query("drop table if exists " ~ source_ref) %}
        {% do run_query(_archive_log_insert_sql(log_ref, 'archived', source_name, rel['type'], archive_schema ~ '.' ~ archive_name, source_rows, archive_rows, 'original dropped')) %}
        {{ log("    archived " ~ archive_rows ~ " rows, original dropped", info=true) }}
      {% else %}
        {% do run_query(_archive_log_insert_sql(log_ref, 'skipped', source_name, rel['type'], archive_schema ~ '.' ~ archive_name, source_rows, archive_rows, 'row count mismatch, original kept')) %}
        {{ log("    ROW COUNT MISMATCH (" ~ source_rows ~ " vs " ~ archive_rows ~ "), original kept", info=true) }}
      {% endif %}
    {% endif %}

  {% elif rel['type'] == 'VIEW' %}
    {% if dry_run %}
      {{ log("  [DRY RUN] would log definition of view " ~ source_name ~ ", then drop it", info=true) }}
    {% else %}
      {{ log("  logging definition and dropping view " ~ source_name, info=true) }}
      {% set view_log_sql %}
        insert into {{ log_ref }}
        select current_timestamp(), '{{ invocation_id }}', 'view_dropped', '{{ source_name }}', 'VIEW'
          , cast(null as string), cast(null as bigint), cast(null as bigint), v.view_definition
          , 'definition kept here, view dropped'
        from `{{ rel['database'] }}`.information_schema.views as v
        where v.table_schema = '{{ rel['schema'] }}'
          and v.table_name = '{{ rel['name'] }}'
      {% endset %}
      {% do run_query(view_log_sql) %}
      {% do run_query("drop view if exists " ~ source_ref) %}
    {% endif %}

  {% elif rel['type'] in shallow_clone_types %}
    {{ log("  skipping shallow clone " ~ source_name ~ " (no data of its own to archive, review and drop by hand)", info=true) }}
    {% if not dry_run %}
      {% do run_query(_archive_log_insert_sql(log_ref, 'skipped', source_name, rel['type'], none, none, none, 'shallow clone, not archived or dropped')) %}
    {% endif %}

  {% else %}
    {{ log("  skipping " ~ rel['type'] ~ " " ~ source_name ~ " (not dbt-managed, drop from its pipeline)", info=true) }}
  {% endif %}
{% endfor %}

{% endmacro %}


{% macro purge_archived_relations(retention_days=30, dry_run=true, archive_schema=none) %}
{#
  Drops tables archived by drop_orphaned_relations once they are older than
  retention_days, and records each purge in archive_log.

  Usage:
    dbt run-operation purge_archived_relations                                                -- dry run
    dbt run-operation purge_archived_relations --args '{dry_run: false, retention_days: 30}'  -- purge
#}
{% if not execute %}
  {{ return(none) }}
{% endif %}

{% set archive_schema = archive_schema or (target.schema ~ '_archive') %}
{% set databases = graph.nodes.values()
     | selectattr("resource_type", "in", ["model", "snapshot", "seed"])
     | map(attribute='database') | unique | list %}

{% set purged = [] %}
{% for database in databases %}
  {% set exists_query %}
    select count(*) from `{{ database }}`.information_schema.tables as t
    where t.table_schema = '{{ archive_schema }}' and t.table_name = 'archive_log'
  {% endset %}
  {% if run_query(exists_query).rows[0][0] > 0 %}
  {% set log_ref = '`' ~ database ~ '`.`' ~ archive_schema ~ '`.archive_log' %}
  {% set due_query %}
    select a.source_object, a.archive_object, a.logged_at
    from {{ log_ref }} as a
    where a.action = 'archived'
      and a.logged_at < timestampadd(day, -{{ retention_days }}, current_timestamp())
      and not exists (
        select 1 from {{ log_ref }} as p
        where p.action = 'purged' and p.archive_object = a.archive_object
      )
  {% endset %}
  {% for row in run_query(due_query).rows %}
    {% set archive_ref = '`' ~ database ~ '`.`' ~ row['archive_object'].split('.')[0] ~ '`.`' ~ row['archive_object'].split('.')[1] ~ '`' %}
    {% if dry_run %}
      {{ log("  [DRY RUN] would purge " ~ database ~ "." ~ row['archive_object'] ~ " (archived " ~ row['logged_at'] ~ ")", info=true) }}
    {% else %}
      {{ log("  purging " ~ database ~ "." ~ row['archive_object'], info=true) }}
      {% do run_query("drop table if exists " ~ archive_ref) %}
      {% do run_query(_archive_log_insert_sql(log_ref, 'purged', row['source_object'], 'MANAGED', row['archive_object'], none, none, 'archive copy dropped after ' ~ retention_days ~ ' days')) %}
    {% endif %}
    {% do purged.append(row['archive_object']) %}
  {% endfor %}
  {% endif %}
{% endfor %}

{% if purged | length == 0 %}
  {{ log("No archived relations older than " ~ retention_days ~ " days.", info=true) }}
{% endif %}

{% endmacro %}


{% macro _archive_log_ddl(database, archive_schema) %}
  create table if not exists `{{ database }}`.`{{ archive_schema }}`.archive_log (
      logged_at timestamp
    , invocation_id string
    , action string
    , source_object string
    , object_type string
    , archive_object string
    , source_row_count bigint
    , archive_row_count bigint
    , view_definition string
    , note string
  )
{% endmacro %}


{% macro _archive_log_insert_sql(log_ref, action, source_object, object_type, archive_object, source_rows, archive_rows, note) %}
  insert into {{ log_ref }} values (
      current_timestamp()
    , '{{ invocation_id }}'
    , '{{ action }}'
    , '{{ source_object }}'
    , '{{ object_type }}'
    , {{ "'" ~ archive_object ~ "'" if archive_object is not none else 'null' }}
    , {{ source_rows if source_rows is not none else 'null' }}
    , {{ archive_rows if archive_rows is not none else 'null' }}
    , null
    , '{{ note }}'
  )
{% endmacro %}
