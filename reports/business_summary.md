# Delivery ETA Predictor — Business Summary

## The problem in one sentence

Customers are promised a delivery date, and when the order arrives after it, they leave 1-star reviews — so we need a promise we can actually keep, without promising so late that customers don't order at all.

## What we found (from 96,478 delivered orders, public Brazilian marketplace data used as a stand-in)

- **8 in 100 orders arrive late** (after the estimated date). The typical order takes 10 days; the slowest 10% take more than 23 days.
- **The carrier journey is the bottleneck, not the seller.** The time from the carrier picking the parcel up to the customer receiving it is 70% of the total delivery time. Sellers hand parcels over in under 2 days on average. Fixing seller speed won't fix lateness; the carrier leg will.
- **Lateness clusters.** It spikes in February–March 2018 (up to 21% late) and in the far north-east states (up to 24% late), while São Paulo sits at 6%. A single national promise fits nobody well.
- **Late costs ratings.** Late orders score **2.6 out of 5** on average vs **4.3** for on-time orders, and nearly half of late orders (46%) get a 1-star review.

## What we built

A model that predicts a **delivery range** for each order — a typical time and a promised date — using only information known when the order is placed (route distance, basket, and the seller's track record on earlier orders). It was tested on the most recent three months of orders, which it had never seen.

## The result

| | Old estimate | New model promise |
|---|---|---|
| Orders on time | 94.5% | **95.1%** |
| Average promised wait | 20.8 days | **16.6 days** |

**Same reliability, 4 fewer days promised per order.** The model keeps its promise slightly more often while asking customers to wait less — about 77,500 days of promised waiting removed across the 18,524 test orders.

## The trade-off to manage

Promising longer always looks safer, but every extra day costs orders: past the model's promise, each additional day buys barely 1 point of on-time rate. And a short promise that fails is the worst of both worlds — a lost sale *and* a 1-star review. The promise should be judged on on-time rate **and** promised days together, never on one alone.

## What we recommend

1. **Promise the model's p90 date, not the median.** The median would be late 3 times in 10.
2. **Test it live** against the current estimate, measuring conversion and late rate together.
3. **Watch the far states and peak months** — that is where the promise breaks first.
4. **Next:** add weather, driver supply and warehouse load, and re-check why February–March 2018 went wrong.

## Limits (read before reusing these numbers)

The data is Brazilian, from 2016–2018, and stands in for a generic marketplace — the method transfers, the exact numbers do not. Promises are in whole days; traffic, weather and warehouse load are not in the model; and no conversion data exists here, so no sales gain is claimed.
