{% macro d365_sales_origin(origin, customer_ref, original_origin=none, original_customer_ref=none) %}
{#-
    EDW-197 (DIM_SALES_CHANNEL v1.2, Open Decision 4): the sales origin a D365 order or invoice
    resolves its channel from, through REF_SALES_ORIGIN_MAP.

    D365 has no Tippi Toes origin: Tippi Toes storefront orders post under BigComUSA with the
    header CUSTOMERREF 'TT-<BigCommerce order number>' (US storefront 'REVDANCE-...', Canada
    'REVCANADA-...'). Every one of the 503 orders with a TT- reference matched a BigCommerce TT
    store order by number (Nov 30 2026), from Sep 30 2024. Those resolve to the derived origin
    'BigComTT', which the crosswalk maps to BC_TT. Every other row keeps its own SALESORIGINID,
    unchanged.

    Returns take the channel of the original sale (EDW-197 decision 2): pass the original sale's
    order header origin and reference, and a return of a TT store sale resolves to BigComTT
    whatever its own header says. Return headers never carry a TT- reference themselves.

    Args:
      origin, customer_ref:                   the row's own header SALESORIGINID and CUSTOMERREF
      original_origin, original_customer_ref: the original sale's order header (returns only); omit
                                              where the model has no original sale to look at
-#}
case
    when ({{ origin }} = 'BigComUSA' and upper(trim({{ customer_ref }})) rlike '^TT-[0-9]+$')
    {%- if original_origin is not none and original_customer_ref is not none %}
      or ({{ original_origin }} = 'BigComUSA' and upper(trim({{ original_customer_ref }})) rlike '^TT-[0-9]+$')
    {%- endif %}
    then 'BigComTT'
    else {{ origin }}
end
{% endmacro %}
