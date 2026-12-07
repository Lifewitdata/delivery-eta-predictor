-- ============================================================
-- Delivery ETA Predictor — In-Depth SQL Analysis
-- Dataset: Olist Brazilian E-Commerce Public Dataset
-- Dialect: Google BigQuery Standard SQL
-- Replace `olist.` with your dataset name before running.
-- Verified results (from the notebook, 95,990 delivered orders
-- in the modelling table, 99,441 orders total, Sep 2016–Oct 2018):
--   median delivery 10.22 days, carrier transit 7.10 days (69.5%),
--   late rate 8.11%, LightGBM MAE 3.43 vs 5.77 state baseline,
--   model p90 95.1% on-time at 16.61 days vs Olist 20.80 days,
--   late orders 2.57 stars vs on-time 4.30 stars.
-- ============================================================

-- ------------------------------------------------------------
-- 1. DATA UNDERSTANDING — row counts, date range, status mix
-- ------------------------------------------------------------

-- 1.1 Row counts for every table you join
SELECT 'orders' AS table_name, COUNT(*) AS rows FROM `olist.olist_orders_dataset`
UNION ALL SELECT 'order_items', COUNT(*) FROM `olist.olist_order_items_dataset`
UNION ALL SELECT 'customers', COUNT(*) FROM `olist.olist_customers_dataset`
UNION ALL SELECT 'order_payments', COUNT(*) FROM `olist.olist_order_payments_dataset`
UNION ALL SELECT 'order_reviews', COUNT(*) FROM `olist.olist_order_reviews_dataset`
UNION ALL SELECT 'products', COUNT(*) FROM `olist.olist_products_dataset`
UNION ALL SELECT 'sellers', COUNT(*) FROM `olist.olist_sellers_dataset`
UNION ALL SELECT 'geolocation', COUNT(*) FROM `olist.olist_geolocation_dataset`;

-- 1.2 Date range and order status — what period can we actually model?
SELECT
  MIN(order_purchase_timestamp) AS first_order,
  MAX(order_purchase_timestamp) AS last_order,
  order_status,
  COUNT(*) AS orders
FROM `olist.olist_orders_dataset`
GROUP BY order_status
ORDER BY orders DESC;

-- 1.3 Missing timestamps — how many delivered orders lose a stage?
SELECT
  COUNT(*) AS delivered_orders,
  SUM(CASE WHEN order_approved_at IS NULL THEN 1 ELSE 0 END) AS missing_approved_at,
  SUM(CASE WHEN order_delivered_carrier_date IS NULL THEN 1 ELSE 0 END) AS missing_carrier_date,
  SUM(CASE WHEN order_delivered_customer_date IS NULL THEN 1 ELSE 0 END) AS missing_customer_date,
  SUM(CASE WHEN order_estimated_delivery_date IS NULL THEN 1 ELSE 0 END) AS missing_estimated_date
FROM `olist.olist_orders_dataset`
WHERE order_status = 'delivered';

-- 1.4 Timestamp errors — carrier date before approval, delivery before carrier
-- Verified: 1,350 carrier-before-approval, 23 delivery-before-carrier.
SELECT
  SUM(CASE WHEN order_delivered_carrier_date < order_approved_at THEN 1 ELSE 0 END) AS carrier_before_approval,
  SUM(CASE WHEN order_delivered_customer_date < order_delivered_carrier_date THEN 1 ELSE 0 END) AS delivery_before_carrier
FROM `olist.olist_orders_dataset`
WHERE order_status = 'delivered';

-- ------------------------------------------------------------
-- 2. DELAY DIAGNOSIS — split delivery time into stages
-- The strongest part of the project. The fix depends on the stage:
-- slow handover = seller problem, long transit = carrier / distance problem.
-- ------------------------------------------------------------

-- 2.1 Median days per stage, and each stage's share of the total
SELECT
  APPROX_QUANTILES(DATE_DIFF(order_delivered_customer_date, order_purchase_timestamp, DAY), 2)[OFFSET(1)] AS median_delivery_days,
  APPROX_QUANTILES(DATE_DIFF(order_approved_at, order_purchase_timestamp, DAY), 2)[OFFSET(1)] AS median_approval_days,
  APPROX_QUANTILES(DATE_DIFF(order_delivered_carrier_date, order_approved_at, DAY), 2)[OFFSET(1)] AS median_handover_days,
  APPROX_QUANTILES(DATE_DIFF(order_delivered_customer_date, order_delivered_carrier_date, DAY), 2)[OFFSET(1)] AS median_transit_days
FROM `olist.olist_orders_dataset`
WHERE order_status = 'delivered'
  AND order_delivered_carrier_date >= order_approved_at
  AND order_delivered_customer_date >= order_delivered_carrier_date;

-- 2.2 Distribution of delivery time — how spread out is it?
SELECT
  APPROX_QUANTILES(DATE_DIFF(order_delivered_customer_date, order_purchase_timestamp, DAY), 100)[OFFSET(50)] AS p50_days,
  APPROX_QUANTILES(DATE_DIFF(order_delivered_customer_date, order_purchase_timestamp, DAY), 100)[OFFSET(90)] AS p90_days,
  APPROX_QUANTILES(DATE_DIFF(order_delivered_customer_date, order_purchase_timestamp, DAY), 100)[OFFSET(95)] AS p95_days,
  APPROX_QUANTILES(DATE_DIFF(order_delivered_customer_date, order_purchase_timestamp, DAY), 100)[OFFSET(99)] AS p99_days,
  MAX(DATE_DIFF(order_delivered_customer_date, order_purchase_timestamp, DAY)) AS max_days
FROM `olist.olist_orders_dataset`
WHERE order_status = 'delivered';

-- 2.3 Late rate by customer state — one national promise fits nobody
-- Verified worst: AL 23.9%, MA 19.7%. Best: SP 5.9%, MG 5.6%.
SELECT
  c.customer_state,
  COUNT(*) AS delivered_orders,
  ROUND(100.0 * SUM(CASE WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 1 ELSE 0 END) / COUNT(*), 2) AS late_rate_pct,
  APPROX_QUANTILES(DATE_DIFF(o.order_delivered_customer_date, o.order_purchase_timestamp, DAY), 2)[OFFSET(1)] AS median_delivery_days
FROM `olist.olist_orders_dataset` o
JOIN `olist.olist_customers_dataset` c ON o.customer_id = c.customer_id
WHERE o.order_status = 'delivered'
GROUP BY c.customer_state
ORDER BY late_rate_pct DESC;

-- 2.4 Late rate by month — seasonal spikes
-- Verified: Mar 2018 21.4%, Feb 2018 16.0%, Jun 2018 1.4%, Nov 2017 14.3%.
SELECT
  FORMAT_DATE('%Y-%m', DATE(order_purchase_timestamp)) AS order_month,
  COUNT(*) AS delivered_orders,
  ROUND(100.0 * SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date THEN 1 ELSE 0 END) / COUNT(*), 2) AS late_rate_pct
FROM `olist.olist_orders_dataset`
WHERE order_status = 'delivered'
GROUP BY order_month
ORDER BY order_month;

-- 2.5 How generous is the platform's own estimate?
-- Verified: median estimated window 23.23 days vs median actual 10.22 days.
SELECT
  APPROX_QUANTILES(DATE_DIFF(order_estimated_delivery_date, order_purchase_timestamp, DAY), 2)[OFFSET(1)] AS median_estimated_window_days,
  APPROX_QUANTILES(DATE_DIFF(order_delivered_customer_date, order_purchase_timestamp, DAY), 2)[OFFSET(1)] AS median_actual_days,
  APPROX_QUANTILES(DATE_DIFF(order_estimated_delivery_date, order_delivered_customer_date, DAY), 2)[OFFSET(1)] AS median_slack_days
FROM `olist.olist_orders_dataset`
WHERE order_status = 'delivered';

-- 2.6 Slowest sellers by handover (20+ delivered orders)
SELECT
  i.seller_id,
  COUNT(DISTINCT o.order_id) AS delivered_orders,
  ROUND(AVG(DATE_DIFF(o.order_delivered_carrier_date, o.order_approved_at, DAY)), 2) AS mean_handover_days,
  APPROX_QUANTILES(DATE_DIFF(o.order_delivered_carrier_date, o.order_approved_at, DAY), 2)[OFFSET(1)] AS median_handover_days
FROM `olist.olist_orders_dataset` o
JOIN `olist.olist_order_items_dataset` i ON o.order_id = i.order_id
WHERE o.order_status = 'delivered'
  AND o.order_delivered_carrier_date >= o.order_approved_at
GROUP BY i.seller_id
HAVING COUNT(DISTINCT o.order_id) >= 20
ORDER BY median_handover_days DESC
LIMIT 20;

-- 2.7 Late rate by product weight band — does heavy mean late?
SELECT
  CASE
    WHEN p.product_weight_g < 500 THEN 'under 500g'
    WHEN p.product_weight_g < 2000 THEN '500g-2kg'
    WHEN p.product_weight_g < 5000 THEN '2-5kg'
    ELSE 'over 5kg'
  END AS weight_band,
  COUNT(DISTINCT o.order_id) AS delivered_orders,
  ROUND(100.0 * SUM(CASE WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 1 ELSE 0 END) / COUNT(DISTINCT o.order_id), 2) AS late_rate_pct
FROM `olist.olist_orders_dataset` o
JOIN `olist.olist_order_items_dataset` i ON o.order_id = i.order_id
JOIN `olist.olist_products_dataset` p ON i.product_id = p.product_id
WHERE o.order_status = 'delivered'
GROUP BY weight_band
ORDER BY late_rate_pct DESC;

-- ------------------------------------------------------------
-- 3. FEATURE ENGINEERING — the modelling table, in SQL
-- Leakage-safe: only information known at order time.
-- Seller history uses EARLIER orders only (no future leakage).
-- ------------------------------------------------------------

-- 3.1 One row per delivered order, with basket and distance features
-- Distance is haversine from geolocation lat/lng, in km.
-- Verified: median distance 433.8 km; slope 0.63 days per 100 km.
WITH geo AS (
  SELECT geolocation_zip_code_prefix, AVG(geolocation_lat) AS lat, AVG(geolocation_lng) AS lng
  FROM `olist.olist_geolocation_dataset`
  GROUP BY geolocation_zip_code_prefix
),
basket AS (
  SELECT
    order_id,
    COUNT(*) AS n_items,
    COUNT(DISTINCT seller_id) AS n_sellers,
    SUM(price) AS total_price,
    SUM(freight_value) AS total_freight,
    MAX(product_weight_g) AS max_weight_g
  FROM `olist.olist_order_items_dataset` i
  LEFT JOIN `olist.olist_products_dataset` p ON i.product_id = p.product_id
  GROUP BY order_id
)
SELECT
  o.order_id,
  o.order_purchase_timestamp,
  DATE_DIFF(o.order_delivered_customer_date, o.order_purchase_timestamp, DAY) AS delivery_days,
  DATE_DIFF(o.order_estimated_delivery_date, o.order_purchase_timestamp, DAY) AS est_window_days,
  CASE WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 1 ELSE 0 END AS is_late,
  c.customer_state,
  s.seller_state,
  CASE WHEN c.customer_state = s.seller_state THEN 1 ELSE 0 END AS same_state,
  b.n_items, b.n_sellers, b.total_price, b.total_freight, b.max_weight_g,
  -- haversine distance, km
  ROUND(6371 * 2 * ASIN(SQRT(
    POWER(SIN(RADIANS(cgeo.lat - sgeo.lat) / 2), 2) +
    COS(RADIANS(sgeo.lat)) * COS(RADIANS(cgeo.lat)) *
    POWER(SIN(RADIANS(cgeo.lng - sgeo.lng) / 2), 2)
  )), 1) AS distance_km,
  EXTRACT(DAYOFWEEK FROM o.order_purchase_timestamp) AS purchase_dow,
  EXTRACT(HOUR FROM o.order_purchase_timestamp) AS purchase_hour,
  EXTRACT(MONTH FROM o.order_purchase_timestamp) AS purchase_month
FROM `olist.olist_orders_dataset` o
JOIN `olist.olist_customers_dataset` c ON o.customer_id = c.customer_id
JOIN basket b ON o.order_id = b.order_id
JOIN `olist.olist_sellers_dataset` s ON s.seller_id = (
  SELECT seller_id FROM `olist.olist_order_items_dataset` WHERE order_id = o.order_id LIMIT 1
)
LEFT JOIN geo cgeo ON c.customer_zip_code_prefix = cgeo.geolocation_zip_code_prefix
LEFT JOIN geo sgeo ON s.seller_zip_code_prefix = sgeo.geolocation_zip_code_prefix
WHERE o.order_status = 'delivered'
  AND o.order_delivered_customer_date IS NOT NULL;

-- 3.2 Seller history — past handover and past late rate, earlier orders only
-- Expanding mean shifted by one: for each order, use the seller's
-- orders placed BEFORE this one. Never use the current or future order.
SELECT
  o.order_id,
  o.order_purchase_timestamp,
  i.seller_id,
  COUNT(*) OVER (
    PARTITION BY i.seller_id
    ORDER BY o.order_purchase_timestamp
    ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
  ) AS seller_prev_n,
  AVG(DATE_DIFF(o.order_delivered_carrier_date, o.order_approved_at, DAY)) OVER (
    PARTITION BY i.seller_id
    ORDER BY o.order_purchase_timestamp
    ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
  ) AS seller_prev_handover_days,
  AVG(CASE WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 1.0 ELSE 0.0 END) OVER (
    PARTITION BY i.seller_id
    ORDER BY o.order_purchase_timestamp
    ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
  ) AS seller_prev_late_rate
FROM `olist.olist_orders_dataset` o
JOIN `olist.olist_order_items_dataset` i ON o.order_id = i.order_id
WHERE o.order_status = 'delivered';

-- 3.3 Time-based train / test split — the split the model actually uses
-- Train: before Jun 2018 (77,466 orders). Test: Jun–Aug 2018 (18,524 orders).
SELECT
  CASE WHEN order_purchase_timestamp < '2018-06-01' THEN 'train' ELSE 'test' END AS split,
  COUNT(*) AS orders,
  MIN(order_purchase_timestamp) AS first_order,
  MAX(order_purchase_timestamp) AS last_order
FROM `olist.olist_orders_dataset`
WHERE order_status = 'delivered'
GROUP BY split;

-- ------------------------------------------------------------
-- 4. BASELINES — what a simple average would predict
-- Baseline A: customer-state mean. MAE 5.77. Baseline B: state-pair mean. MAE 5.67.
-- LightGBM median: MAE 3.43, MedAE 2.63 — a 40.5% cut vs Baseline A.
-- ------------------------------------------------------------

-- 4.1 Baseline A — mean delivery days by customer state (train only)
SELECT
  c.customer_state,
  ROUND(AVG(DATE_DIFF(o.order_delivered_customer_date, o.order_purchase_timestamp, DAY)), 2) AS state_mean_delivery_days,
  COUNT(*) AS train_orders
FROM `olist.olist_orders_dataset` o
JOIN `olist.olist_customers_dataset` c ON o.customer_id = c.customer_id
WHERE o.order_status = 'delivered'
  AND o.order_purchase_timestamp < '2018-06-01'
GROUP BY c.customer_state
ORDER BY train_orders DESC;

-- 4.2 Baseline B — mean delivery days by seller-state x customer-state pair
SELECT
  s.seller_state,
  c.customer_state,
  ROUND(AVG(DATE_DIFF(o.order_delivered_customer_date, o.order_purchase_timestamp, DAY)), 2) AS pair_mean_delivery_days,
  COUNT(*) AS train_orders
FROM `olist.olist_orders_dataset` o
JOIN `olist.olist_customers_dataset` c ON o.customer_id = c.customer_id
JOIN `olist.olist_order_items_dataset` i ON o.order_id = i.order_id
JOIN `olist.olist_sellers_dataset` s ON i.seller_id = s.seller_id
WHERE o.order_status = 'delivered'
  AND o.order_purchase_timestamp < '2018-06-01'
GROUP BY s.seller_state, c.customer_state
HAVING COUNT(*) >= 20
ORDER BY train_orders DESC;

-- ------------------------------------------------------------
-- 5. PROMISE QUALITY — is the promised date kept?
-- Model p90: 95.1% on-time, 16.61 days promised.
-- Olist's own estimate: 94.5% on-time, 20.80 days promised.
-- 77,549 customer-days of promised waiting removed across 18,524 test orders.
-- ------------------------------------------------------------

-- 5.1 On-time rate of the platform's own estimate, by month
SELECT
  FORMAT_DATE('%Y-%m', DATE(order_purchase_timestamp)) AS order_month,
  COUNT(*) AS delivered_orders,
  ROUND(100.0 * SUM(CASE WHEN order_delivered_customer_date <= order_estimated_delivery_date THEN 1 ELSE 0 END) / COUNT(*), 2) AS on_time_pct,
  ROUND(AVG(DATE_DIFF(order_estimated_delivery_date, order_purchase_timestamp, DAY)), 2) AS mean_promised_days
FROM `olist.olist_orders_dataset`
WHERE order_status = 'delivered'
  AND order_purchase_timestamp >= '2018-06-01'
GROUP BY order_month
ORDER BY order_month;

-- ------------------------------------------------------------
-- 6. CUSTOMER IMPACT — review score, late vs on-time
-- Verified: late 2.57 stars vs on-time 4.30 stars, gap 1.73.
-- 46.2% of late orders are 1-star vs 6.6% of on-time orders.
-- ------------------------------------------------------------

-- 6.1 Mean review by delivery status, with 1-star share
SELECT
  CASE WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 'late' ELSE 'on_time' END AS delivery_status,
  COUNT(*) AS orders,
  ROUND(AVG(r.review_score), 2) AS mean_review_score,
  APPROX_QUANTILES(r.review_score, 2)[OFFSET(1)] AS median_review_score,
  ROUND(100.0 * SUM(CASE WHEN r.review_score = 1 THEN 1 ELSE 0 END) / COUNT(*), 2) AS pct_1_star,
  ROUND(100.0 * SUM(CASE WHEN r.review_score = 5 THEN 1 ELSE 0 END) / COUNT(*), 2) AS pct_5_star
FROM `olist.olist_orders_dataset` o
JOIN `olist.olist_order_reviews_dataset` r ON o.order_id = r.order_id
WHERE o.order_status = 'delivered'
  AND r.review_score IS NOT NULL
GROUP BY delivery_status;

-- 6.2 Review score falls as actual delivery time rises — even when "on time"
SELECT
  CASE
    WHEN DATE_DIFF(o.order_delivered_customer_date, o.order_purchase_timestamp, DAY) <= 5 THEN '0-5 days'
    WHEN DATE_DIFF(o.order_delivered_customer_date, o.order_purchase_timestamp, DAY) <= 10 THEN '6-10 days'
    WHEN DATE_DIFF(o.order_delivered_customer_date, o.order_purchase_timestamp, DAY) <= 15 THEN '11-15 days'
    WHEN DATE_DIFF(o.order_delivered_customer_date, o.order_purchase_timestamp, DAY) <= 25 THEN '16-25 days'
    ELSE 'over 25 days'
  END AS delivery_band,
  COUNT(*) AS orders,
  ROUND(AVG(r.review_score), 2) AS mean_review_score
FROM `olist.olist_orders_dataset` o
JOIN `olist.olist_order_reviews_dataset` r ON o.order_id = r.order_id
WHERE o.order_status = 'delivered'
  AND r.review_score IS NOT NULL
GROUP BY delivery_band
ORDER BY delivery_band;
