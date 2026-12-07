# Delivery ETA Predictor

**Try it live:** https://delivery-eta-predictor-ghnrjfxkpkb8lpnvnkurib.streamlit.app/

Pick a route and a basket, and the app gives you a delivery range — a typical day and a promised day — instead of one guessed number.

---

## The business problem

A customer places an order. At that moment, the shop has to tell them a date: *"your order will arrive by this day."*

That one date decides two things at once.

**Promise too early, and the order arrives late.** The customer waited, the date passed, and the parcel still is not there. In this data, late orders score **2.57 out of 5 on average, against 4.30 for on-time orders**, and **46.2% of late orders get a 1-star review** — against 6.6% for on-time orders. One broken promise turns into a public bad review.

**Promise too late, and the customer never orders.** A 20-day wait looks like a shop that cannot deliver. The customer closes the page and buys somewhere else. Nothing was late, because nothing was ever ordered.

So a delivery promise is not a guess. It is a trade-off, and it has to be judged on **two numbers together**: how often the promise is kept, *and* how many days we ask the customer to wait. A promise that is kept only because we promised 25 days is not a win. A promise of 7 days that fails half the time is worse.

That is the problem this project solves: **give a promised date we can keep about 90% of the time, without asking the customer to wait a day longer than needed.**

### Who cares, and what do they ask?

- **Customers** ask: *"When will it actually arrive?"* They want a date they can trust.
- **Operations / logistics** ask: *"Where does the time go — seller, or carrier?"* The fix is different for each. A slow seller needs seller work. A long transit needs a carrier or route fix.
- **Product / growth** ask: *"If we promise fewer days, do we sell more — and how many late orders does that cost us?"* That can only be answered if we measure on-time rate and promised days together.
- **Customer support** asks: *"Which orders are most likely to go late, before they go late?"* So they can warn the customer first, not apologise after.

### What "good" looks like

1. A promised date that is kept about 9 times in 10.
2. The shortest wait we can promise while keeping that rate.
3. A clear reason when a route is slow — distance, state, seller history — not just "it takes long."
4. A number the business can test live: promise the model's date to half the customers, the old estimate to the other half, and compare late rate *and* orders placed.

## How the data fits together

The data is the **Olist Brazilian E-Commerce Public Dataset** (Kaggle `olistbr/brazilian-ecommerce`; mirror: github `olist/work-at-olist-data`, licence CC BY-NC-SA 4.0). It is a **public stand-in from Brazil** — it stands in for a generic marketplace's order history. It is not data from any client company, and nothing here describes a real company's current operations.

Nine tables, one order at the centre. Everything joins through `order_id`, except products and sellers:

![Olist tables — how the 9 files join](reports/figures/olist_erd.png)

- `olist_orders_dataset` — the centre. Five timestamps per order, and the status. This is where delivery time is measured from.
- `olist_order_items_dataset` — what was in the order: seller, price, freight. Joins on `order_id`, and on `product_id` to products, and on `seller_id` to sellers.
- `olist_order_reviews_dataset` — the review score. Joins on `order_id`. This is how we prove lateness hurts satisfaction.
- `olist_order_payments_dataset` — how the order was paid. Joins on `order_id`.
- `olist_products_dataset` — weight and size. Joins on `product_id`.
- `olist_sellers_dataset` — where the seller is. Joins on `seller_id`, and to geolocation on `zip_code_prefix`.
- `olist_order_customers_dataset` — where the customer is. Joins on `customer_id`, and to geolocation on `zip_code_prefix`.
- `olist_geolocation_dataset` — latitude and longitude. This is how seller-to-customer distance is worked out.
- `product_category_name_translation` — English names for the 71 product categories.

Verified on download (pandas row counts):

| Table | Rows |
|---|---|
| orders | 99,441 |
| order items | 112,650 |
| customers (99,441 rows = **96,096 real people** — customer_id changes per order) | 99,441 |
| order payments | 103,886 |
| order reviews | 99,224 |
| products | 32,951 |
| sellers | 3,095 |
| geolocation | 1,000,163 |
| category translations | 71 |

Date range Sep 2016 – Oct 2018 (usable volume Jan 2017 – Aug 2018). **96,478 orders delivered (97.0%)**; the modelling table is one row per delivered order: **95,990 rows** after dropping orders with no computable seller–customer distance. Item revenue is R$13.59M across all orders (R$13.22M from delivered orders); average item value per order is about R$137. Total payments recorded are R$16.01M (includes freight).

## What we found — the diagnosis first, the model second

The strongest part of this project is not the model. It is splitting delivery time into stages, because the fix depends on the stage.

| Stage | From | To | Median |
|---|---|---|---|
| Approval | order placed | order approved | 0.01 days |
| Seller handover | approved | handed to carrier | 1.85 days |
| Carrier transit | handed to carrier | delivered to customer | 7.10 days |

- **Carrier transit is the stage that drives delivery time.** Median transit 7.10 days — 69.5% of the median 10.22-day delivery — and transit correlates 0.926 with total delivery time, vs 0.385 for seller handover and 0.080 for approval. Approval is negligible. Late orders are late mainly because transit ran long, not because the seller was slow to hand over.
- **Late rate 8.11% overall** (7,826 of 96,478 delivered orders arrived after the estimated delivery date).
- **Lateness is seasonal and spiky:** Mar 2018 hit 21.4% late and Feb 2018 16.0%, vs 1.4% in Jun 2018; Nov 2017 (Black Friday / Christmas) hit 14.3%.
- **Lateness is geographic:** worst customer states AL (23.9%), MA (19.7%), PI (16.0%), CE (15.3%); best-served SP (5.9%) and MG (5.6%). Median delivery ranges from ~7 days in SP to ~26 days in AM.
- **The platform's own estimate is generous:** median estimated window 23.23 days vs median actual delivery 10.22 days — about 12 extra days at the median. That generosity is why the late rate is only 8% despite wide variation in delivery times.
- **Data quality:** 1,350 orders have a carrier date before the approval date and 23 have a delivery date before the carrier date. These are timestamp errors, set to missing and excluded from stage medians.

In plain words: **fix the carrier leg, not the seller.** Sellers hand parcels over in under 2 days on average. The parcel then spends a week in transit. And one national promise fits nobody — São Paulo and the far north-east live in different worlds.

## What we built

A model that predicts a **delivery range** for each order — a typical time (p50) and a promised date (p90) — using only information known when the order is placed.

Features (leakage-safe — nothing from after the order is used):

- Haversine seller-to-customer distance, and a same-state flag
- Product weight, volume, freight value, number of items, number of sellers
- Seller history from **earlier orders only** (past average handover, past late rate, expanding mean shifted by one)
- Purchase weekday / hour / month, and a Nov–Dec sale flag
- The estimated delivery window shown at checkout (known at order time, so allowed)

Actual carrier / delivery dates and review scores are never features.

**Time-based split:** train on orders before Jun 2018 (77,466), test on Jun–Aug 2018 (18,524) — the latest months, never seen in training.

**Models:** LightGBM regression (absolute-error objective) for the median, and a second LightGBM with a quantile objective (alpha = 0.9) for the p90 promised date. Section 8 of the notebook compares 9 models on the same split and the same 19 features.

## Model results (test: Jun–Aug 2018, 18,524 orders)

| Model | RMSE (days) | R² | MAE (days) | MedAE (days) |
|---|---|---|---|---|
| Baseline A: customer-state mean | 7.01 | -0.457 | 5.77 | 5.41 |
| Baseline B: seller-state × customer-state pair mean | 6.97 | -0.443 | 5.67 | 5.28 |
| Ridge (baseline) | 5.91 | -0.037 | 4.43 | 3.68 |
| Random Forest | 6.28 | -0.171 | 4.74 | 3.95 |
| XGBoost | 5.77 | 0.011 | 4.14 | 3.28 |
| HistGBR | 5.50 | 0.103 | 4.03 | 3.30 |
| **LightGBM median** | **5.07** | **0.239** | **3.43** | **2.63** |
| CatBoost | 5.57 | 0.079 | 4.04 | 3.23 |
| Stacking Ensemble (HistGBR + XGBoost + LightGBM, Ridge meta) | 5.68 | 0.041 | 4.30 | 3.64 |

LightGBM cuts MAE by 40.5% vs the state baseline. Half of all predictions land within 2.63 days of the actual delivery; 40.3% are within ±2 days and 77.9% within ±5 days. Most important features: the seller's past handover time, seller–customer distance, the estimated window, and the seller's order history. Errors are largest in the same remote states with the highest late rates.

Two honest results: the stacking ensemble does **not** beat LightGBM (RMSE 5.68 vs 5.07), and R² is low everywhere — negative for both baselines, Ridge and Random Forest, meaning worse than predicting the test-set mean. The test months shifted and delivery times are noisy; this is not a 0.82 R² problem, and it should not be compared to one.

## The promise — the business headline

| | p50 (median) | p90 (promised date) |
|---|---|---|
| Mean predicted days | 9.94 | 16.61 |
| Share of test orders delivered by then (target) | 69.7% (~50%) | **95.1% (~90%)** |

| Promise | On-time rate | Mean promised days |
|---|---|---|
| Olist's own estimate | 94.5% | 20.80 |
| Model p50 (not recommended) | 69.7% | 9.94 |
| **Model p90** | **95.1%** | **16.61** |

The model's p90 promise beats the platform's own estimate **on both axes**: slightly better on-time rate (95.1% vs 94.5%) while promising **4.19 fewer days per order** — 77,549 customer-days of waiting removed from the promise across the 18,524 test orders. By month, the model also holds up where the old estimate breaks down: in Aug 2018 the old estimate was on-time only 89.6% of the time vs 94.6% for the model promise.

The p90 **over-covers** (95.1% vs the 90% target): the promise is conservative and could be tightened by ~1–2 days in future tuning, but only with a fresh out-of-sample check. The p50 runs optimistic out of sample (69.7% arrive by it, not 50%) — it is a central forecast, not a promise. The average p90–p50 gap is 6.66 days: short predictable routes get a narrow range, long remote routes a wide one.

The trade-off curve (promise = p90 + k days) flattens fast past p90: +1 day buys 1.2 points of on-time rate, +2 buys 2.0, +3 buys 2.6. Below p90 the cost is steep: promising 2 days less drops on-time rate to 89.8%.

**Central trade-off, stated plainly:** promising longer cuts late deliveries but may lower conversion; promising shorter looks attractive but creates late orders. Report both the on-time rate and the average promised days — do not claim a gain from the on-time rate alone. Conversion is not in this dataset and was not measured; no conversion gain is claimed here.

## Customer impact — late vs on-time

| | Mean review score | Median | Share of 1-star reviews |
|---|---|---|---|
| On-time | 4.30 | 5 | 6.6% |
| Late | 2.57 | 2 | 46.2% |

Gap: **1.73 stars**. Slow delivery alone also hurts even when "on time": mean review score falls steadily as actual delivery time rises. The same pattern holds against the model's p90 promise — orders that miss the model's promised date rate lower than orders that meet it.

## Limitations

- **Brazil is not the Middle East.** Distances, states, carriers and customer expectations are Brazilian. The *method* transfers; the fitted numbers do not.
- **Day-level promises, not minutes.** The promise is in whole days; intraday cut-offs and same-day dispatch are invisible.
- **No traffic, weather, warehouse load or driver supply.** The model only sees what Olist recorded. The Feb–Mar 2018 late spike is a reminder that unobserved shocks exist.
- **p90 over-covers (95.1% vs a 90% target).** The promise is conservative; recalibration could shave ~1–2 days off, with a fresh out-of-sample check.
- **The model leans on the estimated-window feature.** If the platform's estimate policy changes, the model must be retrained.
- **No conversion data.** The cost of promising longer (lost orders) is a trade-off to test, not a number in this dataset.

## How to run

```bash
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt

# Notebook (132 cells, sections 1–8, executes end-to-end, 0 errors)
jupyter nbconvert --to notebook --execute delivery-eta-predictor.ipynb \
  --output delivery-eta-predictor.ipynb --ExecutePreprocessor.timeout=1800

# App — or open the live app above
streamlit run app/streamlit_app.py
```

The raw Olist CSVs (about 120 MB) are not in the repo — download the 9 files into `data/raw/` per `data/README.md` before running the notebook.

## Files

- `delivery-eta-predictor.ipynb` — the full analysis (132 cells, sections 1–8)
- `app/streamlit_app.py` — two tabs: enter a route and basket, see the ETA range (p50/p90); explore the dark 4-panel figures
- `data/raw/` — the 9 Olist CSVs as downloaded
- `data/README.md` — source, licence, download, verified row counts
- `data/processed/delivery_table.csv` — one row per delivered order (95,990 rows)
- `data/processed/test_predictions.csv` — test-set predictions with baselines (18,524 rows)
- `data/processed/model_comparison.csv` — RMSE / R² / MAE / MedAE for all 9 models (Section 8)
- `models/lgbm_median.pkl`, `models/lgbm_p90.pkl`, `models/feature_columns.json`, `models/state_codes.json`, `models/city_coords.csv`, `models/route_defaults.csv`
- `reports/figures/` — 14 charts, including the two dark 4-panel figures (`eda_dark_4panel.png`, `model_comparison_dark_4panel.png`) and the table diagram (`olist_erd.png`)
- `reports/business_summary.md` — one-page non-technical summary
- `requirements.txt` — pinned versions actually tested (now including xgboost and catboost for Section 8)
- `.gitignore` — excludes `.venv/`, `__pycache__/`, raw data and `.streamlit/`; model files are committed

## Next steps

1. Add weather, driver supply and warehouse load as features; re-check the Feb–Mar 2018 spike.
2. Recalibrate the p90 model (e.g. conformal adjustment) to hit 90% coverage instead of 95.1%.
3. Test promised dates in a live A/B experiment: shorter model promise vs the current estimate, measuring conversion **and** late rate together — never one without the other.
4. Retrain monthly; monitor p90 coverage and MAE on the latest month as the drift signal.
