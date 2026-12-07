"""Delivery ETA Predictor — Streamlit app.

Two tabs:
1. Predict ETA — enter a route (seller state/city -> customer state/city) plus
   basket details and see the predicted delivery range: p50 (median) and p90
   (the promised date).
2. Explore the data — the two dark 4-panel figures from notebook Section 8
   (EDA and 7-model comparison), same dark style as the food-delivery sample.

Models are the two LightGBM models trained in delivery-eta-predictor.ipynb on
the Olist Brazilian E-Commerce Public Dataset (public stand-in data).
No live data, no company data.
"""
import json
import math
from datetime import date, timedelta
from pathlib import Path

import joblib
import pandas as pd
import streamlit as st

BASE = Path(__file__).resolve().parent.parent
MODELS = BASE / "models"
FIGURES = BASE / "reports" / "figures"

st.set_page_config(page_title="Delivery ETA Predictor", layout="wide")

# Dark theme, matching the Section 8 figures (dark navy, white text).
st.markdown(
    """
    <style>
    .stApp { background-color: #0e1e2f; }
    [data-testid="stAppViewContainer"] { background-color: #0e1e2f; }
    [data-testid="stHeader"] { background-color: #0e1e2f; }
    h1, h2, h3, h4, p, label { color: #ffffff !important; }
    [data-testid="stMetricValue"], [data-testid="stMetricLabel"] { color: #ffffff !important; }
    [data-testid="stCaption"] { color: #b8c4d0 !important; }
    </style>
    """,
    unsafe_allow_html=True,
)
st.title("Delivery ETA Predictor")
st.write(
    "How long will this order take — and what date can we promise? "
    "The p90 date is the promise: on held-out orders from Jun–Aug 2018, "
    "95.1% of orders arrived by their predicted p90 date."
)


@st.cache_resource
def load_assets():
    median_model = joblib.load(MODELS / "lgbm_median.pkl")
    p90_model = joblib.load(MODELS / "lgbm_p90.pkl")
    features = json.loads((MODELS / "feature_columns.json").read_text())
    state_codes = json.loads((MODELS / "state_codes.json").read_text())
    city_coords = pd.read_csv(MODELS / "city_coords.csv")
    route_defaults = pd.read_csv(MODELS / "route_defaults.csv")
    return median_model, p90_model, features, state_codes, city_coords, route_defaults


median_model, p90_model, FEATURES, STATE_CODES, CITY_COORDS, ROUTE_DEFAULTS = load_assets()

GLOBAL_MEDIAN_HANDOVER = 2.46   # days, from the training data (see notebook, section 7)
GLOBAL_MEDIAN_LATE_RATE = 0.049  # past late rate, from the training data


def haversine_km(lat1, lon1, lat2, lon2):
    p = math.pi / 180
    a = (0.5 - math.cos((lat2 - lat1) * p) / 2
         + math.cos(lat1 * p) * math.cos(lat2 * p) * (1 - math.cos((lon2 - lon1) * p)) / 2)
    return 12742 * math.asin(math.sqrt(a))


def coords_for(state, city):
    row = CITY_COORDS[(CITY_COORDS["state"] == state) & (CITY_COORDS["city"] == city)]
    if len(row) == 0:
        row = CITY_COORDS[CITY_COORDS["state"] == state]
    return float(row["lat"].median()), float(row["lng"].median())


tab_predict, tab_explore = st.tabs(["Predict ETA", "Explore the data"])

with tab_predict:
    states = sorted(CITY_COORDS["state"].unique().tolist())

    st.subheader("Route")
    col1, col2 = st.columns(2)
    with col1:
        seller_state = st.selectbox("Seller state", states, index=states.index("SP"))
        seller_cities = sorted(CITY_COORDS.loc[CITY_COORDS["state"] == seller_state, "city"].unique().tolist())
        seller_city = st.selectbox("Seller city", seller_cities, index=0)
    with col2:
        customer_state = st.selectbox("Customer state", states, index=states.index("RJ"))
        customer_cities = sorted(CITY_COORDS.loc[CITY_COORDS["state"] == customer_state, "city"].unique().tolist())
        customer_city = st.selectbox("Customer city", customer_cities, index=0)

    st.subheader("Basket")
    c1, c2, c3 = st.columns(3)
    with c1:
        n_items = st.number_input("Number of items", min_value=1, max_value=21, value=1)
        n_sellers = st.number_input("Number of sellers", min_value=1, max_value=5, value=1)
    with c2:
        max_weight_g = st.number_input("Heaviest item (g)", min_value=0, max_value=40000, value=700)
        total_freight = st.number_input("Total freight (R$)", min_value=0.0, max_value=500.0, value=16.0)
    with c3:
        total_volume = st.number_input("Total volume (cm³)", min_value=0, max_value=500000, value=20000)
        total_price = st.number_input("Order value (R$)", min_value=0.0, max_value=7000.0, value=75.0)

    st.subheader("Order timing and seller history")
    c1, c2, c3 = st.columns(3)
    with c1:
        purchase_month = st.selectbox("Purchase month", list(range(1, 13)), index=date.today().month - 1)
        purchase_dow = st.selectbox("Purchase weekday", ["Monday", "Tuesday", "Wednesday", "Thursday",
                                                         "Friday", "Saturday", "Sunday"],
                                    index=date.today().weekday())
    with c2:
        purchase_hour = st.slider("Purchase hour", 0, 23, 12)
        sale_period = st.checkbox("Nov–Dec sale period", value=purchase_month in (11, 12))
    with c3:
        seller_prev_handover = st.number_input("Seller's past avg handover (days)",
                                               min_value=0.0, max_value=30.0, value=GLOBAL_MEDIAN_HANDOVER)
        seller_prev_late = st.slider("Seller's past late rate", 0.0, 1.0, GLOBAL_MEDIAN_LATE_RATE)
        seller_prev_n = st.number_input("Seller's past orders", min_value=0, max_value=5000, value=50)

    default_est = ROUTE_DEFAULTS.loc[ROUTE_DEFAULTS["customer_state"] == customer_state,
                                     "median_est_days"]
    default_est = float(default_est.iloc[0]) if len(default_est) else 23.0
    est_window = st.number_input("Estimated delivery window shown at checkout (days)",
                                 min_value=1.0, max_value=60.0, value=round(default_est, 1))

    if st.button("Predict delivery time"):
        s_lat, s_lng = coords_for(seller_state, seller_city)
        c_lat, c_lng = coords_for(customer_state, customer_city)
        distance = haversine_km(s_lat, s_lng, c_lat, c_lng)
        row = {
            "distance_km": distance,
            "same_state": int(seller_state == customer_state),
            "max_weight_g": float(max_weight_g),
            "total_weight_g": float(max_weight_g) * int(n_items),
            "total_volume_cm3": float(total_volume),
            "total_freight": float(total_freight),
            "freight_per_item": float(total_freight) / int(n_items),
            "n_items": int(n_items),
            "n_sellers": int(n_sellers),
            "seller_prev_handover": float(seller_prev_handover),
            "seller_prev_late": float(seller_prev_late),
            "seller_prev_n": int(seller_prev_n),
            "purchase_dow": ["Monday", "Tuesday", "Wednesday", "Thursday",
                             "Friday", "Saturday", "Sunday"].index(purchase_dow),
            "purchase_hour": int(purchase_hour),
            "purchase_month": int(purchase_month),
            "est_window_days": float(est_window),
            "sale_period": int(sale_period),
            "customer_state_code": STATE_CODES["customer_state"][customer_state],
            "seller_state_code": STATE_CODES["seller_state"][seller_state],
        }
        X = pd.DataFrame([row])[FEATURES]
        p50 = float(median_model.predict(X)[0])
        p90 = float(p90_model.predict(X)[0])
        today = date.today()
        st.subheader("Predicted delivery")
        st.metric("Distance (seller → customer)", f"{distance:,.0f} km")
        m1, m2 = st.columns(2)
        m1.metric("Typical delivery (p50)", f"{p50:.1f} days",
                  f"around {(today + timedelta(days=round(p50))).strftime('%d %b %Y')}")
        m2.metric("Promised date (p90)", f"{p90:.1f} days",
                  f"promise {(today + timedelta(days=round(p90))).strftime('%d %b %Y')}")
        st.write(
            f"Promise the customer **{(today + timedelta(days=round(p90))).strftime('%d %B %Y')}** "
            f"({p90:.1f} days). On held-out test orders, 95.1% arrived by their p90 date "
            f"— the target is 90%. The typical (p50) delivery is {p50:.1f} days, "
            f"so the range is {p50:.1f}–{p90:.1f} days."
        )
        st.write(
            f"For comparison, the checkout estimate entered here is {est_window:.1f} days. "
            f"On test data the old-style estimate averaged 20.8 promised days at 94.5% on-time; "
            f"the model promise averaged 16.6 days at 95.1% on-time."
        )
        st.caption(
            "Trained on the Olist Brazilian E-Commerce Public Dataset (public stand-in, Brazil, "
            "Sep 2016–Oct 2018). Promises are in whole days; intraday cut-offs, traffic, weather "
            "and warehouse load are not modelled."
        )

with tab_explore:
    st.subheader("Exploratory analysis — dark figures (notebook Section 8)")
    st.write(
        "Same layout as the food-delivery sample — dark navy, four panels, values "
        "labelled — rebuilt from the Olist data in days, not minutes. There are no "
        "traffic or weather panels: Olist records neither. Distance is real haversine km."
    )
    eda_fig = FIGURES / "eda_dark_4panel.png"
    if eda_fig.exists():
        st.image(str(eda_fig), caption="Delivery time — EDA: mean 12.55 days, median 10.21 days; "
                                       "SP 7.2 days vs BA 16.9 days; transit 7.10 days of the total; "
                                       "trend 0.63 days per 100 km.", width="stretch")
    else:
        st.write("EDA figure not built yet — run the notebook Section 8 first.")

    st.subheader("Model comparison — all 7 fitted models (+ 2 baselines)")
    st.write(
        "Same split and features for every model (train before Jun 2018, test Jun–Aug 2018, "
        "18,524 orders). LightGBM stays best; the stacking ensemble does not beat it. "
        "R² is far below the sample's 0.82 — Olist delivery times are noisy and the test "
        "months shifted, so several models score a negative R²."
    )
    comp_fig = FIGURES / "model_comparison_dark_4panel.png"
    if comp_fig.exists():
        st.image(str(comp_fig), caption="LightGBM: RMSE 5.07 days, R² 0.239 — best on every metric. "
                                        "Stacking: RMSE 5.68, R² 0.041.", width="stretch")
    else:
        st.write("Model comparison figure not built yet — run the notebook Section 8 first.")

    comp_csv = BASE / "data" / "processed" / "model_comparison.csv"
    if comp_csv.exists():
        st.dataframe(pd.read_csv(comp_csv).round(3), width="stretch")
    else:
        st.write("Model comparison table not built yet — run the notebook Section 8 first.")
