-- CSE438 Business Intelligence, Group Assignment
-- CarryBee Express: Task 1 (SQL Assessment)
-- SQL environment: PostgreSQL

-- Data import -----------------------------------------------------------
CREATE TABLE customers (
    id            INT PRIMARY KEY,
    name          TEXT,
    address       TEXT                -- format: area, zone, city
);

CREATE TABLE delivery_men (
    id            INT PRIMARY KEY,
    name          TEXT,
    working_area  TEXT,
    joining_date  TIMESTAMP
);

CREATE TABLE orders (
    order_id             BIGINT PRIMARY KEY,
    order_status         TEXT,        -- Delivery, Return or Lost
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

-- Each Excel file was saved as CSV and loaded with psql:
-- \copy customers    FROM 'customers.csv'    WITH (FORMAT csv, HEADER true)
-- \copy delivery_men FROM 'delivery_men.csv' WITH (FORMAT csv, HEADER true)
-- \copy orders       FROM 'orders.csv'       WITH (FORMAT csv, HEADER true)
-- \copy order_logs   FROM 'order_logs.csv'   WITH (FORMAT csv, HEADER true)

-- Data checks -----------------------------------------------------------
SELECT
    (SELECT COUNT(*) FROM orders) AS orders_rows,
    (SELECT COUNT(*) - COUNT(DISTINCT order_id) FROM orders) AS duplicate_order_ids,
    (SELECT COUNT(*) FROM orders
     WHERE order_delivery_date < order_pickup_date) AS negative_durations,
    (SELECT COUNT(*) FROM orders o
     WHERE NOT EXISTS (SELECT 1 FROM order_logs l
                       WHERE l.order_id = o.order_id)) AS orders_without_logs,
    (SELECT COUNT(*) FROM orders o
     WHERE o.order_status <> (SELECT l.current_status FROM order_logs l
                              WHERE l.order_id = o.order_id
                              ORDER BY l.log_creation_time DESC, l.id DESC
                              LIMIT 1)) AS status_mismatch_vs_last_log,
    (SELECT MAX(order_delivery_date) FROM orders) AS max_order_delivery_date;

-- Q1. Delivery success rate, daily average return ratio and SLA breach --
WITH order_sla AS (
    SELECT order_status,
           EXTRACT(EPOCH FROM (order_delivery_date - order_pickup_date))
               / 3600.0 AS aging_hours,
           -- same city: 24 hours, outside city: 48 hours
           CASE WHEN pickup_city = delivery_city THEN 24 ELSE 48 END AS sla_hours
    FROM orders
),
overall AS (
    SELECT COUNT(*) AS total_orders,
           COUNT(*) FILTER (WHERE order_status = 'Delivery') AS delivered_orders,
           COUNT(*) FILTER (WHERE aging_hours > sla_hours) AS sla_breached_orders
    FROM order_sla
),
daily AS (
    -- return ratio of each day, using the date on which the order was closed
    SELECT order_delivery_date::date AS closing_date,
           100.0 * COUNT(*) FILTER (WHERE order_status = 'Return')
               / COUNT(*) AS return_ratio
    FROM orders
    GROUP BY order_delivery_date::date
)
SELECT total_orders,
       delivered_orders,
       ROUND(100.0 * delivered_orders / total_orders, 2) AS delivery_success_rate_pct,
       (SELECT COUNT(*) FROM daily) AS days_with_closures,
       (SELECT ROUND(AVG(return_ratio), 2) FROM daily) AS daily_avg_return_ratio_pct,
       sla_breached_orders,
       ROUND(100.0 * sla_breached_orders / total_orders, 2) AS sla_breach_rate_pct
FROM overall;

-- Q1, supporting result: SLA breach by delivery type
WITH order_sla AS (
    SELECT order_status,
           EXTRACT(EPOCH FROM (order_delivery_date - order_pickup_date))
               / 3600.0 AS aging_hours,
           CASE WHEN pickup_city = delivery_city THEN 24 ELSE 48 END AS sla_hours
    FROM orders
)
SELECT CASE WHEN sla_hours = 24 THEN 'Same-city (24h)'
            ELSE 'Outside-city (48h)' END AS sla_type,
       COUNT(*) AS orders,
       COUNT(*) FILTER (WHERE aging_hours > sla_hours) AS breached,
       ROUND(100.0 * COUNT(*) FILTER (WHERE aging_hours > sla_hours)
             / COUNT(*), 2) AS breach_rate_pct,
       COUNT(*) FILTER (WHERE aging_hours > sla_hours
                        AND order_status = 'Delivery') AS breached_delivered,
       COUNT(*) FILTER (WHERE aging_hours > sla_hours
                        AND order_status = 'Return') AS breached_returned,
       COUNT(*) FILTER (WHERE aging_hours > sla_hours
                        AND order_status = 'Lost') AS breached_lost,
       ROUND(AVG(aging_hours), 1) AS avg_aging_hours
FROM order_sla
GROUP BY sla_hours
ORDER BY sla_hours;

-- Q2. Customers who received more than one order in the last 7 days ------
WITH last_day AS (
    SELECT MAX(order_delivery_date)::date AS d FROM orders
),
repeat_customers AS (
    SELECT o.customer_id
    FROM orders o
    CROSS JOIN last_day
    WHERE o.order_status = 'Delivery'                 -- received = delivered
      AND o.order_delivery_date >= last_day.d - 6     -- last day and 6 days before
    GROUP BY o.customer_id
    HAVING COUNT(*) > 1
)
SELECT COUNT(*) AS customers_with_more_than_one_order_last_7_days
FROM repeat_customers;

-- Q2, supporting table: customer list
WITH last_day AS (
    SELECT MAX(order_delivery_date)::date AS d FROM orders
)
SELECT c.id AS customer_id,
       c.name AS customer_name,
       COUNT(*) AS orders_received_last_7_days,
       STRING_AGG(o.order_id::text, ', ' ORDER BY o.order_delivery_date) AS order_ids,
       MIN(o.order_delivery_date)::date AS first_delivery,
       MAX(o.order_delivery_date)::date AS last_delivery
FROM orders o
JOIN customers c ON c.id = o.customer_id
CROSS JOIN last_day
WHERE o.order_status = 'Delivery'
  AND o.order_delivery_date >= last_day.d - 6
GROUP BY c.id, c.name
HAVING COUNT(*) > 1
ORDER BY orders_received_last_7_days DESC, c.id;

-- Q3. Registered city vs. delivery city mismatch ------------------------
WITH customer_city AS (
    -- address format is "area, zone, city": keep the text after the last comma
    SELECT id, LOWER(TRIM(REGEXP_REPLACE(address, '^.*,', ''))) AS registered_city
    FROM customers
)
SELECT COUNT(DISTINCT o.customer_id) FILTER (
           WHERE LOWER(o.delivery_city) <> c.registered_city) AS customers_with_city_mismatch,
       COUNT(*) FILTER (
           WHERE LOWER(o.delivery_city) <> c.registered_city) AS mismatched_delivered_orders,
       COUNT(DISTINCT o.customer_id) AS customers_with_deliveries
FROM orders o
JOIN customer_city c ON c.id = o.customer_id
WHERE o.order_status = 'Delivery';                    -- received = delivered

-- Q3, supporting result: the same count over every final status
WITH customer_city AS (
    SELECT id, LOWER(TRIM(REGEXP_REPLACE(address, '^.*,', ''))) AS registered_city
    FROM customers
)
SELECT COUNT(DISTINCT o.customer_id) AS customers_any_status,
       (SELECT COUNT(DISTINCT customer_id) FROM orders) AS customers_with_orders,
       COUNT(*) AS mismatched_orders_any_status
FROM orders o
JOIN customer_city c ON c.id = o.customer_id
WHERE LOWER(o.delivery_city) <> c.registered_city;

-- Q4. Top 3 delivery men per delivery city ------------------------------
WITH performance AS (
    SELECT o.delivery_city,
           o.delivery_man_id,
           dm.name AS delivery_man_name,
           COUNT(*) FILTER (WHERE o.order_status = 'Delivery') AS delivered_orders,
           COUNT(*) AS total_orders
    FROM orders o
    JOIN delivery_men dm ON dm.id = o.delivery_man_id
    GROUP BY o.delivery_city, o.delivery_man_id, dm.name
),
ranked AS (
    SELECT *,
           -- a tie is broken by success rate, then by delivery man id
           ROW_NUMBER() OVER (
               PARTITION BY delivery_city
               ORDER BY delivered_orders DESC,
                        1.0 * delivered_orders / total_orders DESC,
                        delivery_man_id
           ) AS city_rank
    FROM performance
)
SELECT delivery_city, city_rank, delivery_man_id, delivery_man_name,
       delivered_orders, total_orders,
       ROUND(100.0 * delivered_orders / total_orders, 1) AS success_rate_pct
FROM ranked
WHERE city_rank <= 3
ORDER BY delivery_city, city_rank;

-- Q5. Tenure above 30 days and return ratio above 20% -------------------
WITH last_day AS (
    SELECT MAX(order_delivery_date)::date AS d FROM orders
),
performance AS (
    SELECT delivery_man_id,
           COUNT(*) AS total_orders,
           COUNT(*) FILTER (WHERE order_status = 'Return') AS returned_orders
    FROM orders
    GROUP BY delivery_man_id
)
SELECT dm.id AS delivery_man_id,
       dm.name AS delivery_man_name,
       dm.working_area,
       last_day.d - dm.joining_date::date AS tenure_days,
       p.total_orders,
       p.returned_orders,
       ROUND(100.0 * p.returned_orders / p.total_orders, 2) AS return_ratio   -- in %
FROM delivery_men dm
JOIN performance p ON p.delivery_man_id = dm.id
CROSS JOIN last_day
WHERE last_day.d - dm.joining_date::date > 30
  AND 100.0 * p.returned_orders / p.total_orders > 20
ORDER BY return_ratio DESC, dm.id;

-- Q6. City Change cases from order logs ---------------------------------
SELECT o.order_id,
       TRIM(SUBSTRING(l.description FROM 'Reason:(.*)$')) AS city_change_reason,
       o.order_status AS final_status,
       ROUND(EXTRACT(EPOCH FROM (o.order_delivery_date - o.order_pickup_date))
             / 3600.0, 2) AS aging_hours,
       -- same SLA rule as Q1, using the final delivery city
       CASE WHEN EXTRACT(EPOCH FROM (o.order_delivery_date - o.order_pickup_date))
                 / 3600.0
                 > CASE WHEN o.pickup_city = o.delivery_city THEN 24 ELSE 48 END
            THEN 'Yes' ELSE 'No' END AS sla_breached
FROM order_logs l
JOIN orders o ON o.order_id = l.order_id
WHERE l.description LIKE '%City Change%'
ORDER BY o.order_id;

-- Q6, second part: how many City Change orders were ultimately returned
SELECT COUNT(*) AS city_change_orders,
       COUNT(*) FILTER (WHERE o.order_status = 'Return') AS returned,
       COUNT(*) FILTER (WHERE o.order_status = 'Delivery') AS delivered,
       COUNT(*) FILTER (WHERE o.order_status = 'Lost') AS lost,
       ROUND(100.0 * COUNT(*) FILTER (WHERE o.order_status = 'Return')
             / COUNT(*), 2) AS return_rate_pct,
       COUNT(*) FILTER (
           WHERE EXTRACT(EPOCH FROM (o.order_delivery_date - o.order_pickup_date))
                 / 3600.0
                 > CASE WHEN o.pickup_city = o.delivery_city THEN 24 ELSE 48 END
       ) AS sla_breached
FROM orders o
WHERE o.order_id IN (SELECT order_id FROM order_logs
                     WHERE description LIKE '%City Change%');

-- Q6, supporting result: returns by city change reason
SELECT TRIM(SUBSTRING(l.description FROM 'Reason:(.*)$')) AS city_change_reason,
       COUNT(*) AS orders,
       COUNT(*) FILTER (WHERE o.order_status = 'Return') AS returned,
       ROUND(100.0 * COUNT(*) FILTER (WHERE o.order_status = 'Return')
             / COUNT(*), 1) AS return_rate_pct
FROM order_logs l
JOIN orders o ON o.order_id = l.order_id
WHERE l.description LIKE '%City Change%'
GROUP BY 1
ORDER BY orders DESC;
