-- Схема для датасета Store Sales (Favorita)
DROP TABLE IF EXISTS train, test, transactions, oil, holidays_events, stores CASCADE;

CREATE TABLE stores (
    store_nbr integer PRIMARY KEY,
    city      text NOT NULL,
    state     text NOT NULL,
    type      char(1) NOT NULL,
    cluster   integer NOT NULL
);

CREATE TABLE train (
    id          integer PRIMARY KEY,
    date        date NOT NULL,
    store_nbr   integer NOT NULL REFERENCES stores(store_nbr),
    family      text NOT NULL,
    sales       double precision NOT NULL,
    onpromotion integer NOT NULL
);

CREATE TABLE test (
    id          integer PRIMARY KEY,
    date        date NOT NULL,
    store_nbr   integer NOT NULL REFERENCES stores(store_nbr),
    family      text NOT NULL,
    onpromotion integer NOT NULL
);

CREATE TABLE transactions (
    date         date NOT NULL,
    store_nbr    integer NOT NULL REFERENCES stores(store_nbr),
    transactions integer NOT NULL,
    PRIMARY KEY (date, store_nbr)
);

CREATE TABLE oil (
    date       date PRIMARY KEY,
    dcoilwtico double precision  -- NULL в выходные и праздники
);

CREATE TABLE holidays_events (
    date        date NOT NULL,
    type        text NOT NULL,
    locale      text NOT NULL,
    locale_name text NOT NULL,
    description text NOT NULL,
    transferred boolean NOT NULL
);
