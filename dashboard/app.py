"""Streamlit dashboard on top of the PostgreSQL marts.

Every chart is fed by a SQL file in analysis/ or a mart view, and each
section can show the query behind it.

    streamlit run dashboard/app.py
"""
from __future__ import annotations

import os
from pathlib import Path

import pandas as pd
import plotly.express as px
import plotly.graph_objects as go
import psycopg
import streamlit as st
from psycopg.types.numeric import FloatLoader

ROOT = Path(__file__).resolve().parent.parent
ANALYSIS = ROOT / "analysis"
DB_URL = os.environ.get("DATABASE_URL", "postgresql://housing:housing@localhost:5432/housing")

# Validated categorical palette, assigned in fixed order (colour follows the country)
PALETTE = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647"]
MAX_COUNTRIES = len(PALETTE)

st.set_page_config(page_title="European Housing & Rates", layout="wide")


@st.cache_data(ttl=600)
def query(sql: str, params: tuple | None = None) -> pd.DataFrame:
    with psycopg.connect(DB_URL) as conn:
        conn.adapters.register_loader("numeric", FloatLoader)  # NUMERIC -> float, not Decimal
        cur = conn.execute(sql, params)
        cols = [c.name for c in cur.description]
        return pd.DataFrame(cur.fetchall(), columns=cols)


def sql_file(name: str) -> str:
    return (ANALYSIS / name).read_text()


def show_sql(name: str) -> None:
    with st.expander(f"SQL: analysis/{name}"):
        st.code(sql_file(name), language="sql")


def style(fig: go.Figure, y_title: str) -> go.Figure:
    fig.update_layout(
        hovermode="x unified",
        margin=dict(l=10, r=10, t=30, b=10),
        legend=dict(orientation="h", y=1.08, x=0, title=None),
        yaxis_title=y_title,
        xaxis_title=None,
        plot_bgcolor="white",
    )
    fig.update_traces(line=dict(width=2))
    fig.update_yaxes(gridcolor="#eeeeee", zeroline=False)
    fig.update_xaxes(showgrid=False)
    return fig


# ---------------------------------------------------------------------------
st.title("European Housing Market & Interest Rates")
st.caption(
    "Data: Eurostat (house price index, HICP) and ECB Data Portal (policy and mortgage rates), "
    "loaded into PostgreSQL by the pipeline in this repo."
)

try:
    panel = query("SELECT * FROM mart.quarterly_panel ORDER BY geo, quarter_start")
except Exception as exc:  # noqa: BLE001
    st.error(f"Could not read the database. Run the pipeline first.\n\n{exc}")
    st.stop()

run = query(
    "SELECT finished_at, rows_loaded FROM core.pipeline_run WHERE status='success' ORDER BY run_id DESC LIMIT 1"
)
if not run.empty:
    st.caption(f"Last successful load: {run.finished_at[0]:%Y-%m-%d %H:%M} · {int(run.rows_loaded[0]):,} raw rows")

countries = panel.loc[~panel.is_aggregate, ["geo", "country"]].drop_duplicates().sort_values("country")
name_by_geo = dict(zip(countries.geo, countries.country))
defaults = [g for g in ["DE", "FR", "ES", "NL"] if g in name_by_geo] or list(name_by_geo)[:4]

# Filters in one row above the charts
f1, f2 = st.columns([3, 1])
selected = f1.multiselect(
    "Countries", options=list(name_by_geo), default=defaults,
    format_func=name_by_geo.get, max_selections=MAX_COUNTRIES,
)
real = f2.toggle("Adjust for inflation", value=False)
if not selected:
    st.info("Pick at least one country.")
    st.stop()

# Colour follows the country, not its position in the current selection
color_map = {name_by_geo[g]: PALETTE[i % MAX_COUNTRIES] for i, g in enumerate(sorted(selected))}
sel = panel[panel.geo.isin(selected)]

# ---------------------------------------------------------------------------
# KPI tiles
latest = query("SELECT * FROM mart.latest_snapshot")
dfr = query("SELECT rate_pct FROM core.policy_rate WHERE rate_type='DFR' ORDER BY effective_date DESC LIMIT 1")
k1, k2, k3 = st.columns(3)
if not dfr.empty:
    k1.metric("ECB deposit rate", f"{float(dfr.rate_pct[0]):.2f} %")
if not latest.empty:
    k2.metric("Median house price growth (YoY)", f"{latest.hpi_yoy_pct.median():.1f} %")
    k3.metric("Countries with falling prices", f"{int((latest.hpi_yoy_pct < 0).sum())} of {len(latest)}")

# ---------------------------------------------------------------------------
st.subheader("House prices" + (" (inflation-adjusted)" if real else ""))
col = "real_hpi" if real else "hpi"
fig = px.line(sel, x="quarter_start", y=col, color="country", color_discrete_map=color_map)
st.plotly_chart(style(fig, "Index, 2015 = 100"), use_container_width=True)

st.subheader("Mortgage rates vs ECB deposit rate")
rates = sel[["quarter_start", "country", "mortgage_rate_pct"]].dropna()
fig = px.line(rates, x="quarter_start", y="mortgage_rate_pct", color="country", color_discrete_map=color_map)
steps = query("SELECT valid_from, rate_pct FROM mart.policy_rate_steps WHERE rate_type='DFR' ORDER BY valid_from")
steps = steps[steps.valid_from >= rates.quarter_start.min()] if not rates.empty else steps
fig.add_trace(go.Scatter(x=steps.valid_from, y=steps.rate_pct, name="ECB deposit rate",
                         line=dict(shape="hv", dash="dot", color="#666666")))
st.plotly_chart(style(fig, "Percent"), use_container_width=True)

# ---------------------------------------------------------------------------
left, right = st.columns(2)
with left:
    st.subheader("Price growth ranking (latest quarter)")
    rank = query(sql_file("01_price_growth_ranking.sql"))
    fig = px.bar(rank.sort_values("yoy_growth_pct"), x="yoy_growth_pct", y="country", orientation="h",
                 color_discrete_sequence=[PALETTE[0]], hover_data=["latest_quarter", "real_index_2015_100"])
    fig.update_layout(height=max(350, 18 * len(rank)), margin=dict(l=10, r=10, t=10, b=10),
                      xaxis_title="YoY change, %", yaxis_title=None, plot_bgcolor="white")
    fig.update_xaxes(gridcolor="#eeeeee", zerolinecolor="#999999")
    st.plotly_chart(fig, use_container_width=True)
    show_sql("01_price_growth_ranking.sql")

with right:
    st.subheader("Buy vs rent")
    one = st.selectbox("Country", selected, format_func=name_by_geo.get)
    aff = query(sql_file("06_affordability.sql"))
    aff = aff[aff.geo == one].melt(
        id_vars="quarter_start", value_vars=["mortgage_payment_index", "rent_index"],
        var_name="series", value_name="index",
    )
    aff["series"] = aff.series.map({"mortgage_payment_index": "Monthly mortgage payment", "rent_index": "Rent"})
    fig = px.line(aff, x="quarter_start", y="index", color="series",
                  color_discrete_sequence=[PALETTE[1], PALETTE[0]])
    st.plotly_chart(style(fig, "Index, 2015 = 100"), use_container_width=True)
    st.caption("Mortgage payment = 25-year annuity on a loan that moves with the house price index.")
    show_sql("06_affordability.sql")

# ---------------------------------------------------------------------------
st.subheader("Analyses")
tabs = st.tabs(["Rate hike impact", "Rate sensitivity", "Valuation", "Decline streaks", "ECB cycles"])
for tab, name in zip(tabs, ["02_rate_hike_impact.sql", "03_rate_sensitivity.sql", "04_valuation_signal.sql",
                            "05_decline_streaks.sql", "07_ecb_rate_cycles.sql"]):
    with tab:
        st.dataframe(query(sql_file(name)), use_container_width=True, hide_index=True)
        show_sql(name)

with st.expander("Data quality checks"):
    st.dataframe(query("SELECT * FROM mart.quality_checks ORDER BY check_name"), hide_index=True)
