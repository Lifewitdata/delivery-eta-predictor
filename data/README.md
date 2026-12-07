# Olist data — delivery ETA predictor
#
# Source: Olist Brazilian E-Commerce Public Dataset
# Kaggle: olistbr/brazilian-ecommerce
# https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce
# Mirror (no Kaggle login needed): github olist/work-at-olist-data
# Licence: CC BY-NC-SA 4.0
#
# Download with the Kaggle CLI:
#   kaggle datasets download -d olistbr/brazilian-ecommerce
#   unzip brazilian-ecommerce.zip into this folder (data/raw/)
# Or download the 9 CSVs from the GitHub mirror above.
#
# Verified row counts, downloaded 7 Dec 2026 (pandas counts):
#   olist_orders_dataset.csv               99,441
#   olist_order_items_dataset.csv         112,650
#   olist_customers_dataset.csv            99,441 rows = 96,096 real people
#   olist_order_payments_dataset.csv      103,886
#   olist_order_reviews_dataset.csv        99,224
#   olist_products_dataset.csv             32,951
#   olist_sellers_dataset.csv               3,095
#   olist_geolocation_dataset.csv       1,000,163
#   product_category_name_translation.csv      71
#
# Date range: Sep 2016 – Oct 2018. 96,478 orders delivered (97.0%).
# The modelling table (data/processed/delivery_table.csv, 95,990 rows) is
# built from these files in the notebook, Section 3. It is NOT raw data.
#
# This is a public stand-in dataset from Brazil. It stands in for a generic
# marketplace's order history — it is not data from any client company.
# See README.md for the mapping and the limits.
