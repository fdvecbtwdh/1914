#!/usr/bin/env python3
"""1914 数据/资源一致性检查：卡牌 JSON 可解析、字段完整、ID 唯一、卡组引用有效。
退出码 = 错误数。"""

import json
import sys
from pathlib import Path

cards = {}

ROOT = Path(__file__).resolve().parent.parent
UNITS_DIR = ROOT / "data" / "cards" / "units"
ORDERS_DIR = ROOT / "data" / "cards" / "orders"
DECKS_DIR = ROOT / "data" / "decks"

REQUIRED_FIELDS = {
    "id": str,
    "name": str,
    "type": str,
    "unit_class": str,
    "cost_g": int,
    "cost_z": int,
    "attack": int,
    "defense": int,
    "abilities": list,
    "rarity": str,
}
# 指令卡没有攻防/兵种/视野字段，单独要求
REQUIRED_ORDER_FIELDS = {
    "id": str,
    "name": str,
    "type": str,
    "cost_k": int,
    "rarity": str,
}
RARITIES = {"common", "silver", "gold"}
# 视野/射程必须是引擎认识的取值
KNOWN_RANGES = {
    "adjacent_4", "adjacent_8", "adjacent_8_forward",
    "front_3x2", "front_3x3", "frontline_only", "column_and_neighbors", "global", "none",
}
errors = []


def err(path, msg):
    errors.append(f"{path}: {msg}")


def check_dir(folder, required, expected_type):
    """扫描一个卡牌目录：字段/类型/唯一性/稀有度/数值/视野射程校验。"""
    if not folder.is_dir():
        errors.append(f"missing directory: {folder}")
        return
    for f in sorted(folder.glob("*.json")):
        try:
            data = json.loads(f.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError) as e:
            err(f, f"invalid JSON: {e}")
            continue
        if not isinstance(data, dict):
            err(f, "top-level JSON must be an object")
            continue
        for field, expected in required.items():
            if field not in data:
                err(f, f"missing field '{field}'")
            elif not isinstance(data[field], expected) or isinstance(data[field], bool):
                err(f, f"field '{field}' has wrong type (expected {expected.__name__})")
        if data.get("type") != expected_type:
            err(f, f"type must be '{expected_type}', got '{data.get('type')}'")
        if "id" in data:
            cid = data["id"]
            if cid in cards:
                err(f, f"duplicate card id '{cid}' (also in {cards[cid]})")
            cards[cid] = f
        if data.get("rarity") not in RARITIES:
            err(f, f"invalid rarity '{data.get('rarity')}'")
        for field in ("cost_g", "cost_z", "cost_k", "cost_oil", "attack", "defense"):
            v = data.get(field)
            if isinstance(v, int) and not isinstance(v, bool) and v < 0:
                err(f, f"'{field}' must be >= 0")
        for field in ("vision_range", "attack_range"):
            if field in data and data[field] not in KNOWN_RANGES:
                err(f, f"unknown {field} '{data[field]}'")
        abilities = data.get("abilities")
        if isinstance(abilities, list) and not all(isinstance(a, str) for a in abilities):
            err(f, "'abilities' must be a list of strings")


def main():
    check_dir(UNITS_DIR, REQUIRED_FIELDS, "unit")
    check_dir(ORDERS_DIR, REQUIRED_ORDER_FIELDS, "order")

    for f in sorted(DECKS_DIR.glob("*.json")):
        try:
            deck = json.loads(f.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError) as e:
            err(f, f"invalid JSON: {e}")
            continue
        for cid in deck.get("cards", []):
            if cid not in cards:
                err(f, f"deck references unknown card '{cid}'")
        starter = deck.get("starter")
        if starter and starter not in cards:
            err(f, f"deck starter references unknown card '{starter}'")

    return finish()


def finish():
    if errors:
        print(f"[validate_data] {len(errors)} ERROR(S):")
        for e in errors:
            print("  ERROR:", e)
    else:
        print(f"[validate_data] OK — {len(cards)} cards, all decks valid")
    sys.exit(min(len(errors), 255))


if __name__ == "__main__":
    main()
