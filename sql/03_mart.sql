-- Витрина для ML: одна строка = дата × магазин × семейство
-- Запуск из корня проекта: psql -d store_sales -f sql/03_mart.sql
-- Пересборка после изменения исходных таблиц: REFRESH MATERIALIZED VIEW mart_sales;

DROP MATERIALIZED VIEW IF EXISTS mart_sales;

CREATE MATERIALIZED VIEW mart_sales AS
WITH
-- 1. train + test в одном наборе; у test sales = NULL
base AS (
    SELECT id, date, store_nbr, family, sales, onpromotion, 'train'::text AS split
    FROM train
    UNION ALL
    SELECT id, date, store_nbr, family, NULL::double precision, onpromotion, 'test'
    FROM test
),

-- 2. Полный календарь на весь период train + test
calendar AS (
    SELECT d::date AS date
    FROM generate_series(
        (SELECT min(date) FROM train),
        (SELECT max(date) FROM test),
        interval '1 day'
    ) AS d
),

-- 3. Нефть: forward fill (цена последнего торгового дня).
--    grp растёт на каждой известной цене, внутри группы одна непустая цена.
oil_grp AS (
    SELECT c.date,
           o.dcoilwtico,
           count(o.dcoilwtico) OVER (ORDER BY c.date) AS grp
    FROM calendar c
    LEFT JOIN oil o ON o.date = c.date
),
oil_filled AS (
    SELECT date,
           COALESCE(
               max(dcoilwtico) OVER (PARTITION BY grp),
               -- самые первые дни без цены (до первого торгового дня) — берём первую известную
               (SELECT dcoilwtico FROM oil WHERE dcoilwtico IS NOT NULL ORDER BY date LIMIT 1)
           ) AS oil_price
    FROM oil_grp
),

-- 4. Праздники, развёрнутые на магазины по охвату.
--    transferred = true: праздник перенесён, в эту дату он фактически НЕ отмечался — исключаем.
--    Фактический день переноса приходит отдельной строкой с type = 'Transfer'.
hol AS (
    SELECT h.date, s.store_nbr, h.type, h.locale
    FROM holidays_events h
    JOIN stores s
      ON  h.locale = 'National'
      OR (h.locale = 'Regional' AND s.state = h.locale_name)
      OR (h.locale = 'Local'    AND s.city  = h.locale_name)
    WHERE NOT h.transferred
),

-- 5. Свёртка до одной строки на (дата, магазин) — чтобы JOIN не размножал продажи
hol_agg AS (
    SELECT date,
           store_nbr,
           bool_or(type IN ('Holiday','Transfer','Additional','Bridge') AND locale = 'National') AS is_national_holiday,
           bool_or(type IN ('Holiday','Transfer','Additional','Bridge') AND locale = 'Regional') AS is_regional_holiday,
           bool_or(type IN ('Holiday','Transfer','Additional','Bridge') AND locale = 'Local')    AS is_local_holiday,
           bool_or(type = 'Event')    AS is_event,     -- ЧМ по футболу, Black Friday, землетрясение 2016 и т.п.
           bool_or(type = 'Work Day') AS is_workday    -- выходной, ставший рабочим днём
    FROM hol
    GROUP BY date, store_nbr
)

SELECT
    b.id,
    b.split,
    b.date,
    b.store_nbr,
    b.family,
    b.sales,
    b.onpromotion,

    -- магазин
    s.city,
    s.state,
    s.type    AS store_type,
    s.cluster,

    -- нефть
    o.oil_price,

    -- праздники
    COALESCE(h.is_national_holiday, false) AS is_national_holiday,
    COALESCE(h.is_regional_holiday, false) AS is_regional_holiday,
    COALESCE(h.is_local_holiday,    false) AS is_local_holiday,
    COALESCE(h.is_event,            false) AS is_event,
    COALESCE(h.is_workday,          false) AS is_workday,

    -- итоговый «нерабочий день»: праздник любого охвата
    -- или выходной, если он не объявлен рабочим
    (   COALESCE(h.is_national_holiday OR h.is_regional_holiday OR h.is_local_holiday, false)
     OR (EXTRACT(ISODOW FROM b.date) IN (6, 7) AND NOT COALESCE(h.is_workday, false))
    ) AS is_day_off,

    -- календарь
    EXTRACT(YEAR   FROM b.date)::int AS year,
    EXTRACT(MONTH  FROM b.date)::int AS month,
    EXTRACT(DAY    FROM b.date)::int AS day_of_month,
    EXTRACT(ISODOW FROM b.date)::int AS day_of_week,   -- 1 = пн, 7 = вс
    EXTRACT(WEEK   FROM b.date)::int AS week_of_year,
    EXTRACT(DOY    FROM b.date)::int AS day_of_year,

    -- зарплата в госсекторе: 15-е и последний день месяца
    (   EXTRACT(DAY FROM b.date) = 15
     OR b.date = (date_trunc('month', b.date) + interval '1 month - 1 day')::date
    ) AS is_payday

FROM base b
JOIN stores s          ON s.store_nbr = b.store_nbr
LEFT JOIN oil_filled o ON o.date = b.date
LEFT JOIN hol_agg h    ON h.date = b.date AND h.store_nbr = b.store_nbr;

-- transactions намеренно не включены: для дат test их нет (утечка).
-- Лаговые версии транзакций и продаж считаем в Python.

CREATE UNIQUE INDEX idx_mart_id           ON mart_sales (id);
CREATE INDEX        idx_mart_split        ON mart_sales (split);
CREATE INDEX        idx_mart_store_fam_dt ON mart_sales (store_nbr, family, date);
ANALYZE mart_sales;

-- Проверки
-- a) число строк = train + test, дублей по ключу нет
SELECT
    (SELECT count(*) FROM mart_sales)                                      AS mart_rows,
    (SELECT count(*) FROM train) + (SELECT count(*) FROM test)             AS expected_rows,
    (SELECT count(*) FROM (SELECT 1 FROM mart_sales
                           GROUP BY date, store_nbr, family
                           HAVING count(*) > 1) d)                         AS duplicate_keys;

-- b) пропуски в нефти после заполнения (ожидается 0)
SELECT count(*) AS oil_nulls FROM mart_sales WHERE oil_price IS NULL;

-- c) разбивка по split
SELECT split, count(*), min(date), max(date) FROM mart_sales GROUP BY split ORDER BY split;
