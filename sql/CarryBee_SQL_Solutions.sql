/* =====================================================================
   CarryBee Express Ltd. — Data Analyst Technical Assessment
   Task 1: SQL Assessment
   Dialect : PostgreSQL (12+). Executed and verified on PostgreSQL 19
             (PGlite 0.6.3); answers cross-checked independently in pandas.
   Data    : orders (700), order_logs (4,052), delivery_men (48), customers (180)
   ---------------------------------------------------------------------
   Global assumptions (apply to every question)
   A1. orders.order_status is the final outcome: 'Delivery' = delivered
       successfully, 'Return' = returned, 'Lost' = lost in transit.
   A2. order_delivery_date is the closing timestamp of the consignment
       (delivered / returned / marked lost). Verified: it equals the time
       of the last log row of every order.
   A3. aging_hours = order_delivery_date - order_pickup_date (in hours).
       The SLA clock starts at pickup, because that is when CarryBee takes
       custody of the parcel.
   A4. Same-city = TRIM(pickup_city) = TRIM(delivery_city) -> SLA 24 h,
       otherwise outside-city -> SLA 48 h. Breach = aging_hours > SLA.
   A5. "Received" an order = the order was delivered (order_status =
       'Delivery'). Returned / lost parcels never reached the customer.
   A6. "Last 7 days" and "tenure" are measured against the latest
       order_delivery_date in the data (2026-04-21), not today's date,
       because this is a closed historical dataset.
   ===================================================================== */


/* ---------------------------------------------------------------------
   0. Schema + data load
   --------------------------------------------------------------------- */
--@run schema
CREATE TABLE customers (
    id       INT PRIMARY KEY,
    name     TEXT,
    address  TEXT                      -- format: 'area, zone, city'
);

CREATE TABLE delivery_men (
    id            INT PRIMARY KEY,
    name          TEXT,
    working_area  TEXT,
    joining_date  TIMESTAMP
);

CREATE TABLE orders (
    order_id             BIGINT PRIMARY KEY,
    order_status         TEXT,         -- Delivery | Return | Lost
    customer_id          INT REFERENCES customers(id),
    delivery_man_id      INT REFERENCES delivery_men(id),
    pickup_city          TEXT,
    delivery_city        TEXT,
    order_pickup_date    TIMESTAMP,
    order_delivery_date  TIMESTAMP
);

CREATE TABLE order_logs (
    id                 BIGINT PRIMARY KEY,
    order_id           BIGINT REFERENCES orders(order_id),
    current_status     TEXT,
    description        TEXT,
    city               TEXT,
    log_creation_time  TIMESTAMP,
    log_update_time    TIMESTAMP
);

-- Load (psql). Each .xlsx file was saved as CSV with a header row.
-- \copy customers    FROM 'customers.csv'    WITH (FORMAT csv, HEADER true)
-- \copy delivery_men FROM 'delivery_men.csv' WITH (FORMAT csv, HEADER true)
-- \copy orders       FROM 'orders.csv'       WITH (FORMAT csv, HEADER true)
-- \copy order_logs   FROM 'order_logs.csv'   WITH (FORMAT csv, HEADER true)


/* ---------------------------------------------------------------------
   Data quality checks (run before answering)
   --------------------------------------------------------------------- */
--@run dq_checks
SELECT
    (SELECT COUNT(*) FROM orders)                                       AS orders_rows,
    (SELECT COUNT(*) - COUNT(DISTINCT order_id) FROM orders)           AS duplicate_order_ids,
    (SELECT COUNT(*) FROM orders
      WHERE order_delivery_date < order_pickup_date)                   AS negative_durations,
    (SELECT COUNT(*) FROM orders o
      WHERE NOT EXISTS (SELECT 1 FROM order_logs l
                        WHERE l.order_id = o.order_id))                AS orders_without_logs,
    (SELECT COUNT(*) FROM orders o
      JOIN LATERAL (SELECT current_status FROM order_logs l
                    WHERE l.order_id = o.order_id
                    ORDER BY log_creation_time DESC, id DESC
                    LIMIT 1) last_log ON TRUE
      WHERE last_log.current_status <> o.order_status)                 AS status_mismatch_vs_last_log,
    (SELECT MAX(order_delivery_date) FROM orders)                      AS max_order_delivery_date;


/* =====================================================================
   Q1. Delivery success rate, daily average return ratio, SLA breach
   ---------------------------------------------------------------------
   * Delivery success rate = delivered orders / all closed orders.
     (Lost orders stay in the denominator: a lost parcel is a failed
      delivery for the customer.)
   * Daily return ratio = returned / orders closed that day, grouped by
     the closing date (order_delivery_date). The daily ratios are then
     averaged (simple mean of days), which is what "daily average" means.
   * SLA breach applies to every closed order (A3, A4): a parcel that is
     returned or lost after 60 hours also missed its delivery promise.
   ===================================================================== */
--@run q1_answer
WITH base AS (
    SELECT
        order_id,
        order_status,
        EXTRACT(EPOCH FROM (order_delivery_date - order_pickup_date)) / 3600.0 AS aging_hours,
        CASE WHEN TRIM(pickup_city) = TRIM(delivery_city) THEN 24 ELSE 48 END AS sla_hours
    FROM orders
),
daily AS (
    SELECT
        order_delivery_date::date                         AS closing_date,
        COUNT(*)                                          AS closed_orders,
        COUNT(*) FILTER (WHERE order_status = 'Return')   AS returned_orders
    FROM orders
    GROUP BY order_delivery_date::date
)
SELECT
    (SELECT COUNT(*) FROM base)                                            AS total_orders,
    (SELECT COUNT(*) FROM base WHERE order_status = 'Delivery')            AS delivered_orders,
    (SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE order_status = 'Delivery')
                  / COUNT(*), 2) FROM base)                                AS delivery_success_rate_pct,
    (SELECT COUNT(*) FROM daily)                                           AS days_with_closures,
    (SELECT ROUND(AVG(100.0 * returned_orders / closed_orders), 2)
       FROM daily)                                                         AS daily_avg_return_ratio_pct,
    (SELECT COUNT(*) FROM base WHERE aging_hours > sla_hours)              AS sla_breached_orders,
    (SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE aging_hours > sla_hours)
                  / COUNT(*), 2) FROM base)                                AS sla_breach_rate_pct;

-- Q1 supporting view: SLA breach split by SLA type and final status
--@run q1_sla_breakdown
WITH base AS (
    SELECT
        order_status,
        CASE WHEN TRIM(pickup_city) = TRIM(delivery_city)
             THEN 'Same-city (24h)' ELSE 'Outside-city (48h)' END          AS sla_type,
        EXTRACT(EPOCH FROM (order_delivery_date - order_pickup_date)) / 3600.0 AS aging_hours,
        CASE WHEN TRIM(pickup_city) = TRIM(delivery_city) THEN 24 ELSE 48 END AS sla_hours
    FROM orders
)
SELECT
    sla_type,
    COUNT(*)                                                        AS orders,
    COUNT(*) FILTER (WHERE aging_hours > sla_hours)                 AS breached,
    ROUND(100.0 * COUNT(*) FILTER (WHERE aging_hours > sla_hours) / COUNT(*), 2) AS breach_rate_pct,
    COUNT(*) FILTER (WHERE aging_hours > sla_hours
                     AND order_status = 'Delivery')                 AS breached_delivered,
    COUNT(*) FILTER (WHERE aging_hours > sla_hours
                     AND order_status = 'Return')                   AS breached_returned,
    COUNT(*) FILTER (WHERE aging_hours > sla_hours
                     AND order_status = 'Lost')                     AS breached_lost,
    ROUND(AVG(aging_hours), 1)                                      AS avg_aging_hours
FROM base
GROUP BY sla_type
ORDER BY sla_type DESC;


/* =====================================================================
   Q2. Customers who received more than one order in the last 7 days
   ---------------------------------------------------------------------
   * Window = the last 7 calendar days of the data, i.e. the latest
     delivery day (2026-04-21) and the 6 days before it:
     2026-04-15 00:00 to 2026-04-21 23:59.
   * Only delivered orders count as "received" (A5).
   ===================================================================== */
--@run q2_answer
WITH ref AS (
    SELECT MAX(order_delivery_date)::date AS last_day FROM orders
),
recent AS (
    SELECT o.customer_id, COUNT(*) AS orders_received
    FROM orders o
    CROSS JOIN ref
    WHERE o.order_status = 'Delivery'
      AND o.order_delivery_date >= ref.last_day - 6      -- 7-day window
    GROUP BY o.customer_id
    HAVING COUNT(*) > 1
)
SELECT COUNT(*) AS customers_with_more_than_one_order_last_7_days
FROM recent;

-- Q2 supporting table: the customer list
--@run q2_list
WITH ref AS (
    SELECT MAX(order_delivery_date)::date AS last_day FROM orders
)
SELECT
    c.id                              AS customer_id,
    c.name                            AS customer_name,
    COUNT(*)                          AS orders_received_last_7_days,
    STRING_AGG(o.order_id::text, ', ' ORDER BY o.order_delivery_date) AS order_ids,
    MIN(o.order_delivery_date)::date  AS first_delivery,
    MAX(o.order_delivery_date)::date  AS last_delivery
FROM orders o
JOIN customers c ON c.id = o.customer_id
CROSS JOIN ref
WHERE o.order_status = 'Delivery'
  AND o.order_delivery_date >= ref.last_day - 6
GROUP BY c.id, c.name
HAVING COUNT(*) > 1
ORDER BY orders_received_last_7_days DESC, c.id;


/* =====================================================================
   Q3. Registered city vs delivery city mismatch
   ---------------------------------------------------------------------
   * Registered city = text after the LAST comma of the address
     ('area, zone, city'), trimmed. REGEXP_REPLACE is used instead of a
     fixed SPLIT_PART position so an extra comma in the area still works.
   * Compared case-insensitively and trimmed on both sides.
   * Counts customers with at least one RECEIVED (delivered) order whose
     delivery_city differs from the registered city (A5).
   ===================================================================== */
--@run q3_answer
WITH cust AS (
    SELECT id, LOWER(TRIM(REGEXP_REPLACE(address, '^.*,', ''))) AS registered_city
    FROM customers
)
SELECT
    COUNT(DISTINCT o.customer_id) FILTER (
        WHERE LOWER(TRIM(o.delivery_city)) <> c.registered_city)      AS customers_with_city_mismatch,
    COUNT(*) FILTER (
        WHERE LOWER(TRIM(o.delivery_city)) <> c.registered_city)      AS mismatched_delivered_orders,
    COUNT(DISTINCT o.customer_id)                                     AS customers_with_deliveries
FROM orders o
JOIN cust c ON c.id = o.customer_id
WHERE o.order_status = 'Delivery';

-- Q3 sensitivity check: same logic over ALL orders (any final status)
--@run q3_all_orders
WITH cust AS (
    SELECT id, LOWER(TRIM(REGEXP_REPLACE(address, '^.*,', ''))) AS registered_city
    FROM customers
)
SELECT
    COUNT(DISTINCT o.customer_id)                                        AS customers_any_status,
    (SELECT COUNT(DISTINCT customer_id) FROM orders)                     AS customers_with_orders,
    COUNT(*)                                                             AS mismatched_orders_any_status
FROM orders o
JOIN cust c ON c.id = o.customer_id
WHERE LOWER(TRIM(o.delivery_city)) <> c.registered_city;


/* =====================================================================
   Q4. Top 3 delivery men per delivery city
   ---------------------------------------------------------------------
   * Performance = number of delivered orders (the measure the question
     asks for). Ties are broken by delivery success rate, then by fewer
     returns, then by id, so every city returns exactly 3 riders.
   ===================================================================== */
--@run q4_answer
WITH dm_city AS (
    SELECT
        o.delivery_city,
        o.delivery_man_id,
        dm.name                                              AS delivery_man_name,
        COUNT(*)                                             AS total_orders,
        COUNT(*) FILTER (WHERE o.order_status = 'Delivery')  AS delivered_orders,
        COUNT(*) FILTER (WHERE o.order_status = 'Return')    AS returned_orders
    FROM orders o
    JOIN delivery_men dm ON dm.id = o.delivery_man_id
    GROUP BY o.delivery_city, o.delivery_man_id, dm.name
),
ranked AS (
    SELECT
        *,
        ROUND(100.0 * delivered_orders / total_orders, 1) AS success_rate_pct,
        ROW_NUMBER() OVER (
            PARTITION BY delivery_city
            ORDER BY delivered_orders DESC,
                     1.0 * delivered_orders / total_orders DESC,
                     returned_orders ASC,
                     delivery_man_id ASC
        ) AS city_rank
    FROM dm_city
)
SELECT delivery_city, city_rank, delivery_man_id, delivery_man_name,
       delivered_orders, total_orders, success_rate_pct
FROM ranked
WHERE city_rank <= 3
ORDER BY delivery_city, city_rank;


/* =====================================================================
   Q5. Delivery men with tenure > 30 days AND return ratio > 20%
   ---------------------------------------------------------------------
   * tenure_days = MAX(order_delivery_date)::date - joining_date::date
     (whole days, as the question asks).
   * return_ratio = returned orders / all orders assigned to the rider.
   ===================================================================== */
--@run q5_answer
WITH ref AS (
    SELECT MAX(order_delivery_date)::date AS ref_date FROM orders
),
perf AS (
    SELECT
        delivery_man_id,
        COUNT(*)                                          AS total_orders,
        COUNT(*) FILTER (WHERE order_status = 'Return')   AS returned_orders
    FROM orders
    GROUP BY delivery_man_id
)
SELECT
    dm.id                                             AS delivery_man_id,
    dm.name                                           AS delivery_man_name,
    dm.working_area,
    ref.ref_date - dm.joining_date::date              AS tenure_days,
    p.total_orders,
    p.returned_orders,
    ROUND(100.0 * p.returned_orders / p.total_orders, 2) AS return_ratio_pct
FROM delivery_men dm
JOIN perf p ON p.delivery_man_id = dm.id
CROSS JOIN ref
WHERE ref.ref_date - dm.joining_date::date > 30
  AND 1.0 * p.returned_orders / p.total_orders > 0.20
ORDER BY return_ratio_pct DESC, dm.id;


/* =====================================================================
   Q6. City Change cases from order_logs
   ---------------------------------------------------------------------
   * A City Change is a log row whose description contains
     'City Change', e.g. 'On hold - City Change processed. Delivery City:
     Barishal -> Dhaka. Reason: Customer Provided wrong address'.
     ('On hold - Customer Unreachable' rows are holds, NOT city changes.)
   * city_change_reason = text after 'Reason:'.
   * final_status = orders.order_status (identical to the last log status).
   * aging_hours and sla_breached use the same rule as Q1, with the FINAL
     delivery_city (the city after the change), as the case notes say.
   ===================================================================== */
--@run q6_answer
WITH city_change AS (
    SELECT
        l.order_id,
        TRIM(SUBSTRING(l.description FROM 'Reason:\s*(.*)$'))           AS city_change_reason,
        SUBSTRING(l.description FROM 'Delivery City:\s*([A-Za-z]+)')   AS from_city,
        SUBSTRING(l.description FROM '->\s*([A-Za-z]+)')               AS to_city
    FROM order_logs l
    WHERE l.description ILIKE '%city change%'
),
scored AS (
    SELECT
        cc.order_id,
        cc.city_change_reason,
        cc.from_city,
        cc.to_city,
        o.order_status                                                  AS final_status,
        ROUND(EXTRACT(EPOCH FROM (o.order_delivery_date - o.order_pickup_date)) / 3600.0, 2)
                                                                        AS aging_hours,
        CASE WHEN TRIM(o.pickup_city) = TRIM(o.delivery_city) THEN 24 ELSE 48 END AS sla_hours
    FROM city_change cc
    JOIN orders o ON o.order_id = cc.order_id
)
SELECT
    order_id,
    city_change_reason,
    final_status,
    aging_hours,
    CASE WHEN aging_hours > sla_hours THEN 'Yes' ELSE 'No' END AS sla_breached
FROM scored
ORDER BY order_id;

-- Q6 summary: how many City Change orders were ultimately returned
--@run q6_summary
WITH city_change AS (
    SELECT DISTINCT l.order_id
    FROM order_logs l
    WHERE l.description ILIKE '%city change%'
)
SELECT
    COUNT(*)                                                       AS city_change_orders,
    COUNT(*) FILTER (WHERE o.order_status = 'Return')              AS returned,
    COUNT(*) FILTER (WHERE o.order_status = 'Delivery')            AS delivered,
    COUNT(*) FILTER (WHERE o.order_status = 'Lost')                AS lost,
    ROUND(100.0 * COUNT(*) FILTER (WHERE o.order_status = 'Return') / COUNT(*), 2) AS return_rate_pct,
    COUNT(*) FILTER (WHERE EXTRACT(EPOCH FROM (o.order_delivery_date - o.order_pickup_date)) / 3600.0
                     > CASE WHEN TRIM(o.pickup_city) = TRIM(o.delivery_city) THEN 24 ELSE 48 END)
                                                                   AS sla_breached
FROM city_change cc
JOIN orders o ON o.order_id = cc.order_id;

-- Q6 supporting view: returns by city-change reason
--@run q6_by_reason
SELECT
    TRIM(SUBSTRING(l.description FROM 'Reason:\s*(.*)$'))          AS city_change_reason,
    COUNT(*)                                                       AS orders,
    COUNT(*) FILTER (WHERE o.order_status = 'Return')              AS returned,
    ROUND(100.0 * COUNT(*) FILTER (WHERE o.order_status = 'Return') / COUNT(*), 1) AS return_rate_pct
FROM order_logs l
JOIN orders o ON o.order_id = l.order_id
WHERE l.description ILIKE '%city change%'
GROUP BY 1
ORDER BY orders DESC;
