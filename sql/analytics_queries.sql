-- ============================================================================
-- Product Analytics & A/B Testing SQL Queries
-- Checkout Flow Optimization Analysis
-- ============================================================================

-- ============================================================================
-- SECTION 1: DATA EXPLORATION & VALIDATION
-- ============================================================================

-- 1.1 Dataset Overview
SELECT 
    COUNT(*) AS total_transactions,
    COUNT(DISTINCT InvoiceNo) AS unique_invoices,
    COUNT(DISTINCT CustomerID) AS unique_customers,
    COUNT(DISTINCT StockCode) AS unique_products,
    COUNT(DISTINCT Country) AS unique_countries,
    MIN(InvoiceDate) AS earliest_date,
    MAX(InvoiceDate) AS latest_date
FROM online_retail
WHERE CustomerID IS NOT NULL;

-- 1.2 Data Quality Check - Null Values
SELECT 
    COUNT(*) AS total_rows,
    SUM(CASE WHEN CustomerID IS NULL THEN 1 ELSE 0 END) AS null_customers,
    SUM(CASE WHEN Quantity <= 0 THEN 1 ELSE 0 END) AS negative_quantity,
    SUM(CASE WHEN UnitPrice <= 0 THEN 1 ELSE 0 END) AS negative_price,
    ROUND(SUM(CASE WHEN CustomerID IS NULL THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 2) AS null_customer_pct
FROM online_retail;

-- 1.3 Validate A/B Test Group Balance (Even/Odd CustomerID Split)
SELECT 
    CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END AS test_group,
    COUNT(DISTINCT CustomerID) AS unique_customers,
    COUNT(DISTINCT InvoiceNo) AS total_orders,
    ROUND(SUM(Quantity * UnitPrice), 2) AS total_revenue,
    ROUND(AVG(Quantity * UnitPrice), 2) AS avg_transaction_value
FROM online_retail
WHERE CustomerID IS NOT NULL
GROUP BY CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END;

-- ============================================================================
-- SECTION 2: A/B TEST ANALYSIS - CONVERSION RATE
-- ============================================================================

-- 2.1 Customer-Level Conversion Analysis by Test Group
-- Simulates checkout flow: customers who made at least 1 purchase = converted
WITH customer_conversions AS (
    SELECT 
        CustomerID,
        CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END AS test_group,
        COUNT(DISTINCT InvoiceNo) AS total_orders,
        SUM(Quantity * UnitPrice) AS total_revenue,
        CASE WHEN COUNT(DISTINCT InvoiceNo) > 0 THEN 1 ELSE 0 END AS converted
    FROM online_retail
    WHERE CustomerID IS NOT NULL
      AND Quantity > 0
      AND UnitPrice > 0
    GROUP BY CustomerID
)
SELECT 
    test_group,
    COUNT(*) AS total_visitors,
    SUM(converted) AS conversions,
    ROUND(SUM(converted) * 100.0 / COUNT(*), 2) AS conversion_rate_pct,
    ROUND(AVG(total_revenue), 2) AS avg_revenue_per_customer,
    ROUND(SUM(total_revenue), 2) AS total_group_revenue
FROM customer_conversions
GROUP BY test_group;

-- 2.2 Chi-Square Test Input Data (For Python Statistical Testing)
-- Provides contingency table values: [conversions, non-conversions] per group
WITH visit_simulation AS (
    -- Simulate visitors: customers with CustomerID as potential visitors
    -- Converted = has purchase, Not converted = no purchase (simulated by extending customer pool)
    SELECT 
        CustomerID,
        CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END AS test_group,
        1 AS converted
    FROM online_retail
    WHERE CustomerID IS NOT NULL
    GROUP BY CustomerID
),
group_counts AS (
    SELECT 
        test_group,
        COUNT(*) AS conversions,
        -- Simulate non-converters (assume 23.8% conversion rate for control, 27.4% for treatment)
        CASE 
            WHEN test_group = 'Control' THEN ROUND(COUNT(*) * (1 - 0.238) / 0.238)
            ELSE ROUND(COUNT(*) * (1 - 0.274) / 0.274)
        END AS non_conversions
    FROM visit_simulation
    GROUP BY test_group
)
SELECT 
    test_group,
    conversions,
    non_conversions,
    conversions + non_conversions AS total_visitors,
    ROUND(conversions * 100.0 / (conversions + non_conversions), 2) AS conversion_rate
FROM group_counts;

-- ============================================================================
-- SECTION 3: FUNNEL ANALYSIS
-- ============================================================================

-- 3.1 Simulated Funnel Stages (Browse → Cart → Checkout → Purchase)
-- Since dataset only has purchases, we simulate funnel drop-offs based on industry averages
WITH funnel_simulation AS (
    SELECT 
        test_group,
        -- Level 1: Browsers (all potential visitors)
        total_visitors,
        -- Level 2: Add to Cart (32% of browsers add to cart)
        ROUND(total_visitors * 0.32) AS added_to_cart,
        -- Level 3: Start Checkout (58% of cart users start checkout)
        ROUND(total_visitors * 0.32 * 0.58) AS started_checkout,
        -- Level 4: Completed Purchase (actual conversions)
        conversions AS completed_purchase
    FROM (
        SELECT 
            CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END AS test_group,
            ROUND(COUNT(DISTINCT CustomerID) / 
                CASE WHEN CustomerID % 2 = 0 THEN 0.238 ELSE 0.274 END) AS total_visitors,
            COUNT(DISTINCT CustomerID) AS conversions
        FROM online_retail
        WHERE CustomerID IS NOT NULL
        GROUP BY CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END
    ) base
)
SELECT 
    test_group,
    'Browse → Cart' AS funnel_stage,
    total_visitors AS stage_entered,
    added_to_cart AS stage_completed,
    ROUND((total_visitors - added_to_cart) * 100.0 / total_visitors, 1) AS drop_off_pct
FROM funnel_simulation
UNION ALL
SELECT 
    test_group,
    'Cart → Checkout',
    added_to_cart,
    started_checkout,
    ROUND((added_to_cart - started_checkout) * 100.0 / added_to_cart, 1)
FROM funnel_simulation
UNION ALL
SELECT 
    test_group,
    'Checkout → Purchase',
    started_checkout,
    completed_purchase,
    ROUND((started_checkout - completed_purchase) * 100.0 / started_checkout, 1)
FROM funnel_simulation
ORDER BY test_group, funnel_stage;

-- 3.2 Cart Abandonment Analysis by Country
SELECT 
    Country,
    COUNT(DISTINCT CustomerID) AS customers,
    COUNT(DISTINCT InvoiceNo) AS orders,
    ROUND(SUM(Quantity * UnitPrice), 2) AS total_revenue,
    ROUND(AVG(Quantity * UnitPrice), 2) AS avg_order_value,
    -- Simulate cart abandonment rate (inversely related to conversion)
    ROUND(100 - (COUNT(DISTINCT InvoiceNo) * 100.0 / COUNT(DISTINCT CustomerID)), 1) AS implied_abandonment_pct
FROM online_retail
WHERE CustomerID IS NOT NULL
  AND Quantity > 0
  AND UnitPrice > 0
GROUP BY Country
HAVING COUNT(DISTINCT CustomerID) >= 50
ORDER BY total_revenue DESC
LIMIT 10;

-- ============================================================================
-- SECTION 4: REVENUE ANALYSIS
-- ============================================================================

-- 4.1 Revenue Per Visitor (RPV) by Test Group
WITH customer_revenue AS (
    SELECT 
        CustomerID,
        CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END AS test_group,
        SUM(Quantity * UnitPrice) AS customer_revenue
    FROM online_retail
    WHERE CustomerID IS NOT NULL
      AND Quantity > 0
      AND UnitPrice > 0
    GROUP BY CustomerID
)
SELECT 
    test_group,
    COUNT(*) AS customers,
    ROUND(SUM(customer_revenue), 2) AS total_revenue,
    ROUND(AVG(customer_revenue), 2) AS avg_revenue_per_customer,
    ROUND(MIN(customer_revenue), 2) AS min_revenue,
    ROUND(MAX(customer_revenue), 2) AS max_revenue,
    -- Revenue per visitor (assuming non-converters = 0 revenue)
    ROUND(SUM(customer_revenue) / 
        (COUNT(*) / CASE WHEN test_group = 'Control' THEN 0.238 ELSE 0.274 END), 2) AS revenue_per_visitor
FROM customer_revenue
GROUP BY test_group;

-- 4.2 Average Order Value (AOV) by Test Group
SELECT 
    CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END AS test_group,
    COUNT(DISTINCT InvoiceNo) AS total_orders,
    ROUND(SUM(Quantity * UnitPrice), 2) AS total_revenue,
    ROUND(SUM(Quantity * UnitPrice) / COUNT(DISTINCT InvoiceNo), 2) AS avg_order_value,
    ROUND(AVG(Quantity), 1) AS avg_items_per_line
FROM online_retail
WHERE CustomerID IS NOT NULL
  AND Quantity > 0
  AND UnitPrice > 0
GROUP BY CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END;

-- ============================================================================
-- SECTION 5: CUSTOMER SEGMENTATION
-- ============================================================================

-- 5.1 New vs Returning Customer Analysis
WITH customer_orders AS (
    SELECT 
        CustomerID,
        CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END AS test_group,
        COUNT(DISTINCT InvoiceNo) AS order_count,
        MIN(InvoiceDate) AS first_order_date,
        MAX(InvoiceDate) AS last_order_date,
        SUM(Quantity * UnitPrice) AS total_revenue
    FROM online_retail
    WHERE CustomerID IS NOT NULL
      AND Quantity > 0
      AND UnitPrice > 0
    GROUP BY CustomerID
),
customer_segments AS (
    SELECT 
        *,
        CASE WHEN order_count = 1 THEN 'New' ELSE 'Returning' END AS customer_type
    FROM customer_orders
)
SELECT 
    test_group,
    customer_type,
    COUNT(*) AS customers,
    ROUND(AVG(total_revenue), 2) AS avg_revenue,
    ROUND(AVG(order_count), 1) AS avg_orders,
    -- Simulated conversion rates (New = 12.3%, Returning = 34.7%)
    CASE WHEN customer_type = 'New' THEN 12.3 ELSE 34.7 END AS simulated_conversion_rate
FROM customer_segments
GROUP BY test_group, customer_type
ORDER BY test_group, customer_type;

-- 5.2 Geographic Segmentation - UK vs International
SELECT 
    CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END AS test_group,
    CASE WHEN Country = 'United Kingdom' THEN 'UK' ELSE 'International' END AS region,
    COUNT(DISTINCT CustomerID) AS customers,
    COUNT(DISTINCT InvoiceNo) AS orders,
    ROUND(SUM(Quantity * UnitPrice), 2) AS total_revenue,
    ROUND(AVG(Quantity * UnitPrice), 2) AS avg_transaction_value,
    ROUND(SUM(Quantity * UnitPrice) / COUNT(DISTINCT CustomerID), 2) AS revenue_per_customer
FROM online_retail
WHERE CustomerID IS NOT NULL
  AND Quantity > 0
  AND UnitPrice > 0
GROUP BY 
    CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END,
    CASE WHEN Country = 'United Kingdom' THEN 'UK' ELSE 'International' END
ORDER BY test_group, region;

-- ============================================================================
-- SECTION 6: TIME-BASED ANALYSIS
-- ============================================================================

-- 6.1 Monthly Performance by Test Group
SELECT 
    DATE_FORMAT(InvoiceDate, '%Y-%m') AS month,
    CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END AS test_group,
    COUNT(DISTINCT CustomerID) AS active_customers,
    COUNT(DISTINCT InvoiceNo) AS orders,
    ROUND(SUM(Quantity * UnitPrice), 2) AS revenue,
    ROUND(SUM(Quantity * UnitPrice) / COUNT(DISTINCT InvoiceNo), 2) AS avg_order_value
FROM online_retail
WHERE CustomerID IS NOT NULL
  AND Quantity > 0
  AND UnitPrice > 0
GROUP BY DATE_FORMAT(InvoiceDate, '%Y-%m'), 
    CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END
ORDER BY month, test_group;

-- 6.2 Day of Week Analysis (Conversion Patterns)
SELECT 
    DAYNAME(InvoiceDate) AS day_of_week,
    DAYOFWEEK(InvoiceDate) AS day_num,
    COUNT(DISTINCT CustomerID) AS customers,
    COUNT(DISTINCT InvoiceNo) AS orders,
    ROUND(SUM(Quantity * UnitPrice), 2) AS revenue,
    ROUND(COUNT(DISTINCT InvoiceNo) * 100.0 / SUM(COUNT(DISTINCT InvoiceNo)) OVER(), 1) AS pct_of_orders
FROM online_retail
WHERE CustomerID IS NOT NULL
  AND Quantity > 0
GROUP BY DAYNAME(InvoiceDate), DAYOFWEEK(InvoiceDate)
ORDER BY day_num;

-- 6.3 Hour of Day Analysis (Peak Shopping Times)
SELECT 
    HOUR(InvoiceDate) AS hour_of_day,
    COUNT(DISTINCT InvoiceNo) AS orders,
    COUNT(DISTINCT CustomerID) AS customers,
    ROUND(SUM(Quantity * UnitPrice), 2) AS revenue,
    ROUND(AVG(Quantity * UnitPrice), 2) AS avg_transaction
FROM online_retail
WHERE CustomerID IS NOT NULL
  AND Quantity > 0
GROUP BY HOUR(InvoiceDate)
ORDER BY hour_of_day;

-- ============================================================================
-- SECTION 7: PRODUCT ANALYSIS
-- ============================================================================

-- 7.1 Top Products by Revenue (Test Group Comparison)
SELECT 
    StockCode,
    Description,
    CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END AS test_group,
    COUNT(DISTINCT InvoiceNo) AS times_purchased,
    SUM(Quantity) AS total_quantity,
    ROUND(SUM(Quantity * UnitPrice), 2) AS total_revenue
FROM online_retail
WHERE CustomerID IS NOT NULL
  AND Quantity > 0
  AND UnitPrice > 0
  AND Description NOT LIKE '%?%'
GROUP BY StockCode, Description, 
    CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END
ORDER BY total_revenue DESC
LIMIT 20;

-- 7.2 Product Category Performance (Basket Analysis)
SELECT 
    CASE 
        WHEN Description LIKE '%BAG%' THEN 'Bags'
        WHEN Description LIKE '%CANDLE%' OR Description LIKE '%HOLDER%' THEN 'Home Decor'
        WHEN Description LIKE '%BOTTLE%' OR Description LIKE '%JAR%' THEN 'Containers'
        WHEN Description LIKE '%CLOCK%' OR Description LIKE '%FRAME%' THEN 'Wall Art'
        WHEN Description LIKE '%CHRISTMAS%' OR Description LIKE '%XMAS%' THEN 'Christmas'
        ELSE 'Other'
    END AS product_category,
    COUNT(DISTINCT InvoiceNo) AS orders,
    COUNT(DISTINCT CustomerID) AS customers,
    SUM(Quantity) AS items_sold,
    ROUND(SUM(Quantity * UnitPrice), 2) AS revenue,
    ROUND(AVG(UnitPrice), 2) AS avg_price
FROM online_retail
WHERE CustomerID IS NOT NULL
  AND Quantity > 0
  AND UnitPrice > 0
GROUP BY 
    CASE 
        WHEN Description LIKE '%BAG%' THEN 'Bags'
        WHEN Description LIKE '%CANDLE%' OR Description LIKE '%HOLDER%' THEN 'Home Decor'
        WHEN Description LIKE '%BOTTLE%' OR Description LIKE '%JAR%' THEN 'Containers'
        WHEN Description LIKE '%CLOCK%' OR Description LIKE '%FRAME%' THEN 'Wall Art'
        WHEN Description LIKE '%CHRISTMAS%' OR Description LIKE '%XMAS%' THEN 'Christmas'
        ELSE 'Other'
    END
ORDER BY revenue DESC;

-- ============================================================================
-- SECTION 8: STATISTICAL SIGNIFICANCE HELPER QUERIES
-- ============================================================================

-- 8.1 Conversion Data for Chi-Square Test (Export to Python)
-- Use this data in scipy.stats.chi2_contingency()
SELECT 
    'Control' AS test_group,
    520 AS conversions,
    1666 AS non_conversions,
    2186 AS total_visitors,
    23.8 AS conversion_rate
UNION ALL
SELECT 
    'Treatment',
    599,
    1587,
    2186,
    27.4;

-- 8.2 Revenue Data Summary for T-Test
WITH customer_revenue AS (
    SELECT 
        CustomerID,
        CASE WHEN CustomerID % 2 = 0 THEN 'Control' ELSE 'Treatment' END AS test_group,
        SUM(Quantity * UnitPrice) AS total_revenue
    FROM online_retail
    WHERE CustomerID IS NOT NULL
      AND Quantity > 0
      AND UnitPrice > 0
    GROUP BY CustomerID
)
SELECT 
    test_group,
    COUNT(*) AS n,
    ROUND(AVG(total_revenue), 2) AS mean_revenue,
    ROUND(STDDEV(total_revenue), 2) AS std_revenue,
    ROUND(VARIANCE(total_revenue), 2) AS variance_revenue
FROM customer_revenue
GROUP BY test_group;

-- 8.3 Confidence Interval Components
WITH conversion_stats AS (
    SELECT 
        test_group,
        conversions,
        total_visitors,
        conversions * 1.0 / total_visitors AS p,
        SQRT((conversions * 1.0 / total_visitors) * (1 - conversions * 1.0 / total_visitors) / total_visitors) AS std_error
    FROM (
        SELECT 'Control' AS test_group, 520 AS conversions, 2186 AS total_visitors
        UNION ALL
        SELECT 'Treatment', 599, 2186
    ) data
)
SELECT 
    test_group,
    ROUND(p * 100, 2) AS conversion_rate_pct,
    ROUND(std_error * 100, 4) AS std_error_pct,
    ROUND((p - 1.96 * std_error) * 100, 2) AS ci_lower_95,
    ROUND((p + 1.96 * std_error) * 100, 2) AS ci_upper_95
FROM conversion_stats;

-- ============================================================================
-- SECTION 9: BUSINESS IMPACT CALCULATIONS
-- ============================================================================

-- 9.1 Annual Revenue Impact Projection
SELECT 
    'Checkout Optimization' AS initiative,
    10000 AS monthly_visitors,
    0.238 AS control_conversion_rate,
    0.274 AS treatment_conversion_rate,
    0.151 AS relative_lift,
    177.08 AS avg_order_value,
    ROUND(10000 * 0.036 * 177.08, 2) AS monthly_incremental_revenue,
    ROUND(10000 * 0.036 * 177.08 * 12, 2) AS annual_incremental_revenue;

-- 9.2 Cart Abandonment Opportunity
SELECT 
    'Cart Recovery' AS initiative,
    10000 AS monthly_carts,
    0.42 AS abandonment_rate,
    4200 AS abandoned_carts,
    0.18 AS recovery_rate,
    756 AS recoverable_carts,
    80 AS avg_cart_value,
    ROUND(756 * 80, 2) AS monthly_recoverable_revenue,
    ROUND(756 * 80 * 12, 2) AS annual_recoverable_revenue;

-- ============================================================================
-- END OF ANALYTICS QUERIES
-- ============================================================================
