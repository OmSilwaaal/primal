#!/usr/bin/env python3
"""Builds Resources/USDA/usda.tsv: USDA's reference foods (Foundation, SR Legacy, FNDDS), per 100 g, for matching
photo scans on the phone without a network round trip.

Inputs are FoodData Central's CSV downloads (https://fdc.nal.usda.gov/download-datasets), unzipped:
  python3 scripts/build_usda_pack.py <foundation dir> <sr legacy dir> <survey dir>

Output, one food per line after a header:
  header: "#usda <release names>\t<nutrient ids, comma-separated>"
  food:   fdcId \t type (F Foundation, S SR Legacy, N FNDDS) \t description \t nutrients listed \t idx:value;idx:value
The nutrient list is what the app stores on a meal (MealEntry) plus the energy IDs; "nutrients listed" is the full
count USDA gives (it ranks better-documented records higher, as the search API's results did).
"""
import csv
import os
import sys

KEEP = [1008, 2047, 2048, 1003, 1004, 1005, 1051, 1063, 1079, 1087, 1089, 1090, 1091, 1092, 1093, 1095, 1098,
        1100, 1101, 1103, 1106, 1109, 1114, 1162, 1165, 1166, 1167, 1175, 1177, 1178, 1180, 1183, 1185, 1190,
        1253, 1258, 1272, 1278, 1280, 1313, 1316, 1404, 2000]
INDEX = {n: i for i, n in enumerate(KEEP)}
TYPES = {"foundation_food": "F", "sr_legacy_food": "S", "survey_fndds_food": "N"}


def inner(d):
    """The unzipped folder holds one folder of the same name."""
    subs = [os.path.join(d, s) for s in os.listdir(d) if os.path.isdir(os.path.join(d, s))]
    return subs[0] if len(subs) == 1 and not os.path.exists(os.path.join(d, "food.csv")) else d


def fmt(v):
    s = f"{v:.4g}"
    return s[:-2] if s.endswith(".0") else s


def main(dirs, out):
    foods = {}
    for d in dirs:
        d = inner(d)
        # FNDDS rows name nutrients by their old number ("208" energy) instead of the ID (1008).
        with open(os.path.join(d, "nutrient.csv"), newline="", encoding="utf-8") as f:
            by_number = {}
            for row in csv.DictReader(f):
                try:
                    by_number[int(float(row["nutrient_nbr"]))] = int(row["id"])
                except ValueError:
                    pass
        with open(os.path.join(d, "food.csv"), newline="", encoding="utf-8") as f:
            for row in csv.DictReader(f):
                t = TYPES.get(row["data_type"])
                if t:
                    desc = " ".join(row["description"].replace("\t", " ").split())
                    foods[int(row["fdc_id"])] = {"t": t, "d": desc, "n": {}, "count": 0}
        with open(os.path.join(d, "food_nutrient.csv"), newline="", encoding="utf-8") as f:
            for row in csv.DictReader(f):
                food = foods.get(int(row["fdc_id"]))
                if not food or not row["amount"]:
                    continue
                amount = float(row["amount"])
                if amount <= 0:
                    continue
                food["count"] += 1
                nid = int(row["nutrient_id"])
                if nid < 1000:
                    nid = by_number.get(nid, 0)
                if nid in INDEX:
                    food["n"][INDEX[nid]] = amount
    names = " ".join(os.path.basename(inner(d).rstrip("/")) for d in dirs)
    with open(out, "w", encoding="utf-8") as f:
        f.write(f"#usda {names}\t{','.join(map(str, KEEP))}\n")
        kept = 0
        for fdc in sorted(foods):
            food = foods[fdc]
            if not food["n"]:
                continue
            pairs = ";".join(f"{i}:{fmt(v)}" for i, v in sorted(food["n"].items()))
            f.write(f"{fdc}\t{food['t']}\t{food['d']}\t{food['count']}\t{pairs}\n")
            kept += 1
    print(f"{kept} foods -> {out} ({os.path.getsize(out) / 1e6:.1f} MB)")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    here = os.path.dirname(os.path.abspath(__file__))
    out_dir = os.path.join(here, "..", "Resources", "USDA")
    os.makedirs(out_dir, exist_ok=True)
    main(sys.argv[1:], os.path.join(out_dir, "usda.tsv"))
