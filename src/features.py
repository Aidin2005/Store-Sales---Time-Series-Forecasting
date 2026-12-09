"""Загрузка витрины mart_sales и построение признаков для LightGBM.

Логика повторяет Modeling.ipynb: признаки из продаж сдвинуты минимум на 16 дней
(горизонт прогноза), признаки промо могут смотреть вперёд, потому что onpromotion
известен для test заранее.
"""
from pathlib import Path

import numpy as np
import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
MART_PATH = ROOT / 'data' / 'mart_sales.csv'

START_DATE = '2015-07-01'   # до этой даты часть категорий не записывалась (вывод EDA)
H = 16                      # горизонт прогноза, дней

CAT_COLUMNS = ['split', 'family', 'city', 'state', 'store_type']
BOOL_COLUMNS = ['is_national_holiday', 'is_regional_holiday', 'is_local_holiday',
                'is_event', 'is_day_off', 'is_payday']
BASE_FEATURES = (['store_nbr', 'family', 'store_type', 'cluster', 'city',
                  'onpromotion', 'oil_price']
                 + BOOL_COLUMNS
                 + ['day_of_week', 'day_of_month', 'month'])


def load_mart(path=MART_PATH):
    """Витрина с правильными типами, только надёжный период с 2015-07-01."""
    df = pd.read_csv(path, parse_dates=['date'], true_values=['t'], false_values=['f'],
                     dtype={c: 'category' for c in CAT_COLUMNS})
    return df[df.date >= START_DATE].reset_index(drop=True)


def wide_table(df, values):
    """Широкая таблица: строки — все даты подряд, столбцы — пары магазин × категория."""
    wide = df.pivot(index='date', columns=['store_nbr', 'family'], values=values)
    return wide.reindex(pd.date_range(df.date.min(), df.date.max()))


def sales_features(df):
    """Лаги и скользящие средние продаж (лог-шкала), все со сдвигом не меньше H дней."""
    wide = wide_table(df, 'sales')
    wide.loc[wide.index.strftime('%m-%d') == '12-25'] = 0   # 25.12 магазины закрыты
    log_wide = np.log1p(wide)
    base = log_wide.shift(H)
    return {
        'lag_16': base,
        'lag_21': log_wide.shift(21),
        'lag_28': log_wide.shift(28),
        'mean_7': base.rolling(7).mean(),
        'mean_14': base.rolling(14).mean(),
        'mean_28': base.rolling(28).mean(),
        'mean_56': base.rolling(56).mean(),
        'dow_mean_4w': (log_wide.shift(21) + log_wide.shift(28)
                        + log_wide.shift(35) + log_wide.shift(42)) / 4,
        'zero_share_28': (wide.shift(H) == 0).rolling(28).mean(),
    }


def promo_features(df):
    """Признаки промо: уровень сегодня, обычный уровень, отклонение и промо на 7 дней вперёд."""
    log_promo = np.log1p(wide_table(df, 'onpromotion').fillna(0))
    mean_28 = log_promo.rolling(28).mean()
    return {
        'promo_log': log_promo,
        'promo_mean_28': mean_28,
        'promo_rel': log_promo - mean_28,
        'promo_next7': log_promo[::-1].rolling(7, min_periods=1).mean()[::-1],
    }


def build_dataset(df, with_promo=True):
    """Возвращает (data, features): витрина + признаки, список столбцов для модели.

    with_promo=False — модель 1 (без промо-признаков), True — модель 2.
    """
    feats = sales_features(df)
    if with_promo:
        feats.update(promo_features(df))

    long = pd.concat({name: w.unstack() for name, w in feats.items()}, axis=1)
    long.index.names = ['store_nbr', 'family', 'date']
    data = df.merge(long.reset_index(), on=['store_nbr', 'family', 'date'], how='left')

    for c in ['store_nbr', 'cluster']:     # номера-ярлыки, а не числа
        data[c] = data[c].astype('category')
    for c in BOOL_COLUMNS:
        data[c] = data[c].astype(int)

    return data, BASE_FEATURES + list(feats)


def train_mask(data):
    """Строки train, пригодные для обучения."""
    return ((data.split == 'train')
            & (data.date >= '2015-09-15')                                         # полная история для mean_56
            & ~((data.date.dt.month == 1) & (data.date.dt.day == 1))              # 1 января магазины закрыты
            & ~((data.store_nbr.astype(int) == 52) & (data.date < '2017-04-20')))  # магазин 52 ещё не открыт
