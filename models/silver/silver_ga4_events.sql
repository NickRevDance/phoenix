{{ config(
    materialized = 'incremental',
    unique_key = 'digital_event_key',
    incremental_strategy = 'merge',
    on_schema_change = 'sync_all_columns',
    liquid_clustered_by = ['event_date'],
    merge_exclude_columns = ['etl_insert_datetime']
) }}

{%- set raw_columns = [
    'event_timestamp', 'event_name', 'event_params', 'event_previous_timestamp', 'event_value_in_usd',
    'event_bundle_sequence_id', 'event_server_timestamp_offset', 'user_id', 'user_pseudo_id', 'privacy_info',
    'user_properties', 'user_first_touch_timestamp', 'user_ltv', 'device', 'geo', 'app_info', 'traffic_source',
    'stream_id', 'platform', 'event_dimensions', 'ecommerce', 'items', 'collected_traffic_source', 'is_active_user',
    'batch_event_index', 'batch_page_id', 'batch_ordering_id', 'session_traffic_source_last_click', 'publisher',
    'event_original_occurrence_timestamp', '_databricks_row_hash'
] %}

with

property_events as (
{% for prop in var('ga4_properties') %}
    select
          '{{ prop | upper }}'                                                  as property_code
        , to_date(b.event_date, 'yyyyMMdd')                                     as event_date
        {%- for c in raw_columns %}
        , b.{{ c }}
        {%- endfor %}
    from {{ ref('bronze_ga4_' ~ prop ~ '_events') }} b
    {%- if is_incremental() %}
    -- behind this property's own latest date, so a late or stopped feed is picked up where it left off
    where b.event_date >= (
        select date_format(date_sub(coalesce(max(t.event_date), date'2000-01-01'), {{ var('digital_event_lookback_days') }}), 'yyyyMMdd')
        from {{ this }} t
        where t.property_code = '{{ prop | upper }}'
    )
    {%- endif %}
    {%- if not loop.last %}
    union all
    {%- endif %}
{% endfor %}
),

keyed as (

    select
          {{ generate_surrogate_key([
                "'GA4'", "p.property_code", "coalesce(p.user_pseudo_id, '')", "coalesce(p.event_timestamp, 0)",
                "coalesce(p.event_name, '')", "coalesce(p.batch_page_id, 0)", "coalesce(p.batch_ordering_id, 0)",
                "coalesce(p.batch_event_index, 0)"
          ]) }} as digital_event_key
        , p.*
    from property_events p
    -- raw keeps every version GA4 exports of an event; only the last one landed stays
    left anti join {{ ref('silver_stage_ga4_superseded_event') }} se
        on se.property_code = p.property_code
        and se._databricks_row_hash = p._databricks_row_hash

),

latest as (

    -- one row per event even if a new version lands between the stage build and this one; the next run settles it
    select k.*
    from keyed k
    qualify row_number() over (
        partition by k.digital_event_key
        order by k.event_bundle_sequence_id desc, k._databricks_row_hash
    ) = 1

),

changed as (

    select l.*
    from latest l
    {%- if is_incremental() %}
    -- only new or restated events, so etl_update_datetime says when an event last changed
    left anti join {{ this }} t
        on t.digital_event_key = l.digital_event_key
        and t._databricks_row_hash = l._databricks_row_hash
    {%- endif %}

)

select
      c.digital_event_key
    , c.property_code
    , c.event_date
    , timestamp_micros(c.event_timestamp)                                   as event_datetime_utc
    {%- for c in raw_columns %}
    , c.{{ c }}
    {%- endfor %}

    -- session
    , {{ ga4_event_param('ga_session_id', 'int', 'c.event_params') }}       as ga_session_id
    , {{ ga4_event_param('ga_session_number', 'int', 'c.event_params') }}   as ga_session_number
    , {{ ga4_event_param('session_engaged', 'text', 'c.event_params') }}    as session_engaged
    , {{ ga4_event_param('engagement_time_msec', 'int', 'c.event_params') }} as engagement_time_msec
    , c.privacy_info.analytics_storage                                      as analytics_storage

    -- page
    , {{ ga4_event_param('page_location', 'string', 'c.event_params') }}    as page_location
    , {{ ga4_event_param('page_referrer', 'string', 'c.event_params') }}    as page_referrer
    , {{ ga4_event_param('page_title', 'string', 'c.event_params') }}       as page_title
    , {{ ga4_event_param('entrances', 'int', 'c.event_params') }}           as entrances
    , {{ ga4_event_param('search_term', 'text', 'c.event_params') }}        as search_term
    , {{ ga4_event_param('link_domain', 'string', 'c.event_params') }}      as link_domain
    , {{ ga4_event_param('link_url', 'string', 'c.event_params') }}         as link_url
    , {{ ga4_event_param('form_id', 'text', 'c.event_params') }}            as form_id

    -- session source, GA4's last non-direct click
    , c.session_traffic_source_last_click.cross_channel_campaign.source     as session_source
    , c.session_traffic_source_last_click.cross_channel_campaign.medium     as session_medium
    , c.session_traffic_source_last_click.cross_channel_campaign.campaign_name as session_campaign_value
    , c.session_traffic_source_last_click.cross_channel_campaign.default_channel_group as ga4_default_channel_group
    , c.session_traffic_source_last_click.manual_campaign.campaign_id       as session_manual_campaign_id
    , c.session_traffic_source_last_click.manual_campaign.content           as session_content
    , c.session_traffic_source_last_click.manual_campaign.term              as session_term
    , c.session_traffic_source_last_click.google_ads_campaign.campaign_id   as google_ads_campaign_id
    , c.session_traffic_source_last_click.google_ads_campaign.campaign_name as google_ads_campaign_name

    -- device and geography
    , c.device.category                                                     as device_category
    , c.device.operating_system                                             as device_operating_system
    , c.device.web_info.browser                                             as device_browser
    , c.geo.country                                                         as geo_country
    , c.geo.region                                                          as geo_region

    -- items
    , case when c.items is not null then size(c.items) end                  as item_count
    , case when size(c.items) > 0 then
          aggregate(c.items, cast(0 as bigint), (acc, i) -> acc + coalesce(i.quantity, 0))
      end                                                                   as item_quantity
    , nullif(try_element_at(c.items, 1).item_id, '(not set)')               as first_item_id
    , coalesce(
          nullif(try_element_at(c.items, 1).item_list_name, '(not set)')
        , {{ ga4_event_param('item_list_name', 'string', 'c.event_params') }}
      )                                                                     as item_list_name

    -- value; the ecommerce record has no currency, so it comes from the parameter
    , {{ amount(ga4_event_param('value', 'number', 'c.event_params')) }}    as event_value
    , {{ ga4_event_param('currency', 'string', 'c.event_params') }}         as currency_code
    , case when c.event_name = 'purchase' then
          coalesce(
              nullif(nullif(trim(c.ecommerce.transaction_id), '(not set)'), '')
            , nullif(nullif(trim({{ ga4_event_param('transaction_id', 'text', 'c.event_params') }}), '(not set)'), '')
          )
      end                                                                   as transaction_id
    , case when c.event_name = 'purchase' then
          {{ amount('coalesce(c.ecommerce.purchase_revenue, ' ~ ga4_event_param('value', 'number', 'c.event_params') ~ ')') }}
      end                                                                   as purchase_revenue
    , case when c.event_name = 'purchase' then
          {{ amount('c.ecommerce.purchase_revenue_in_usd') }}
      end                                                                   as purchase_revenue_in_usd
    , case when c.event_name = 'purchase' then
          c.ecommerce.total_item_quantity
      end                                                                   as total_item_quantity

    , 'phoenix_raw.ga4_' || lower(c.property_code) || '.events'             as record_source_table
    , {{ audit_columns() }}
from changed c
