{% macro email_pattern() %}
{#- An email-shaped value, @ or URL-encoded (%40, %2540). The redaction and its test share it. -#}
'[A-Za-z0-9._%+-]+(@|%(25)*40)[A-Za-z0-9.-]+[.][A-Za-z]{2,}'
{%- endmacro %}

{% macro redact_email(expression) %}
{#- Replaces each email-shaped value inside the text with [redacted]. -#}
regexp_replace({{ expression }}, {{ email_pattern() }}, '[redacted]')
{%- endmacro %}

{% macro page_host(url) %}
{#- Lower-cased host of a URL; NULL when it does not parse. -#}
lower(try_parse_url({{ url }}, 'HOST'))
{%- endmacro %}

{% macro page_path(url) %}
{#- Normalised path of a URL by the url_key rule, emails redacted; NULL when the URL does not parse. -#}
case
        when try_parse_url({{ url }}, 'HOST') is not null
        then coalesce({{ redact_email(url_key("try_parse_url(" ~ url ~ ", 'PATH')")) }}, '/')
      end
{%- endmacro %}

{% macro digital_tag(expression) %}
{#- One part of a traffic source: redacted, lower-cased, trimmed, (not set) when missing. -#}
coalesce(nullif(lower(trim({{ redact_email(expression) }})), ''), '(not set)')
{%- endmacro %}

{% macro digital_traffic_source_key(account, source, medium, campaign_value, channel_group) %}
{#- Key of dim_digital_traffic_source. The parts go through digital_tag here, so every caller hashes the same text. -#}
xxhash64({{ account }}, {{ digital_tag(source) }}, {{ digital_tag(medium) }}, {{ digital_tag(campaign_value) }}, {{ digital_tag(channel_group) }})
{%- endmacro %}
