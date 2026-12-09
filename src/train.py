"""Обучение LightGBM: проверка на валидации или прогноз для Kaggle.

Запуск из корня проекта:
    python src/train.py --mode valid               # RMSLE модели 2 на последних 16 днях train
    python src/train.py --mode valid --model 1     # то же для модели 1 (без промо)
    python src/train.py --mode submit              # обучение на всём train и submission_promo.csv
    python src/train.py --mode submit --model 1    # submission.csv для модели 1
"""
import argparse

import lightgbm as lgb
import numpy as np
import pandas as pd

from features import ROOT, build_dataset, load_mart, train_mask

VALID_START = pd.Timestamp('2017-07-31')   # последние 16 дней train
SAMPLE_PATH = ROOT / 'store-sales-time-series-forecasting' / 'sample_submission.csv'

PARAMS = dict(
    n_estimators=500,
    learning_rate=0.05,
    num_leaves=255,
    min_child_samples=50,
    subsample=0.8, subsample_freq=1,
    colsample_bytree=0.8,
    random_state=42, verbose=-1,
)


def rmsle(y_true, y_pred):
    return np.sqrt(np.mean((np.log1p(y_pred) - np.log1p(y_true)) ** 2))


def baseline(df):
    """Планка без модели: среднее за 14 дней по паре × коэффициент дня недели по категории."""
    fit = df[(df.split == 'train') & (df.date < VALID_START)]
    valid = df[(df.split == 'train') & (df.date >= VALID_START)]
    keys = ['store_nbr', 'family']
    mean14 = (fit[fit.date >= VALID_START - pd.Timedelta(days=14)]
              .groupby(keys, observed=True)['sales'].mean().rename('pred'))
    last56 = fit[fit.date >= VALID_START - pd.Timedelta(days=56)]
    k = (last56.groupby(['family', 'day_of_week'], observed=True)['sales'].mean()
         / last56.groupby('family', observed=True)['sales'].mean()).rename('k').reset_index()
    b = valid.merge(mean14, on=keys, how='left').merge(k, on=['family', 'day_of_week'], how='left')
    return rmsle(b.sales, b.pred * b.k.fillna(1))


def validate(df, data, features):
    mask = train_mask(data)
    fit = data[mask & (data.date < VALID_START)]
    valid = data[(data.split == 'train') & (data.date >= VALID_START)]

    model = lgb.LGBMRegressor(**PARAMS)
    model.fit(fit[features], np.log1p(fit.sales),
              eval_set=[(valid[features], np.log1p(valid.sales))],
              callbacks=[lgb.log_evaluation(100)])
    pred = np.expm1(model.predict(valid[features])).clip(0)

    print(f'планка (среднее 14 дней × день недели): {baseline(df):.4f}')
    print(f'RMSLE модели на валидации:              {rmsle(valid.sales, pred):.4f}')


def submit(data, features, out_path):
    full = data[train_mask(data)]
    model = lgb.LGBMRegressor(**PARAMS)
    model.fit(full[features], np.log1p(full.sales))

    test = data[data.split == 'test']
    sub = pd.DataFrame({'id': test.id, 'sales': np.expm1(model.predict(test[features])).clip(0)})
    sub.to_csv(out_path, index=False)

    print(f'сохранено: {out_path} ({len(sub)} строк, пропусков: {sub.sales.isna().sum()})')
    if SAMPLE_PATH.exists():
        sample = pd.read_csv(SAMPLE_PATH)
        print('id совпадают с sample_submission:', set(sub.id) == set(sample.id))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--mode', choices=['valid', 'submit'], default='valid')
    parser.add_argument('--model', type=int, choices=[1, 2], default=2,
                        help='1 — без промо-признаков, 2 — с промо-признаками')
    parser.add_argument('--out', default=None, help='куда сохранить прогноз (для --mode submit)')
    args = parser.parse_args()

    df = load_mart()
    data, features = build_dataset(df, with_promo=(args.model == 2))
    print(f'строк: {len(data)}, признаков: {len(features)}')

    if args.mode == 'valid':
        validate(df, data, features)
    else:
        default = 'submission_promo.csv' if args.model == 2 else 'submission.csv'
        submit(data, features, ROOT / (args.out or default))


if __name__ == '__main__':
    main()
