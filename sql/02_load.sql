\copy stores          FROM 'store-sales-time-series-forecasting/stores.csv'          WITH (FORMAT csv, HEADER true)
\copy train           FROM 'store-sales-time-series-forecasting/train.csv'           WITH (FORMAT csv, HEADER true)
\copy test            FROM 'store-sales-time-series-forecasting/test.csv'            WITH (FORMAT csv, HEADER true)
\copy transactions    FROM 'store-sales-time-series-forecasting/transactions.csv'    WITH (FORMAT csv, HEADER true)
\copy oil             FROM 'store-sales-time-series-forecasting/oil.csv'             WITH (FORMAT csv, HEADER true)
\copy holidays_events FROM 'store-sales-time-series-forecasting/holidays_events.csv' WITH (FORMAT csv, HEADER true)

CREATE INDEX idx_train_date       ON train (date);
CREATE INDEX idx_train_store_fam  ON train (store_nbr, family, date);
ANALYZE;

SELECT 'stores' t, count(*) FROM stores UNION ALL
SELECT 'train', count(*) FROM train UNION ALL
SELECT 'test', count(*) FROM test UNION ALL
SELECT 'transactions', count(*) FROM transactions UNION ALL
SELECT 'oil', count(*) FROM oil UNION ALL
SELECT 'holidays_events', count(*) FROM holidays_events;
