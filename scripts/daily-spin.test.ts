import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  DAILY_SPIN_MILESTONES,
  DAILY_SPIN_POOLS,
  advanceDailySpinPosition,
  milestoneColor,
  weightedPick,
} from "../supabase/functions/_shared/daily-spin/logic.ts";

test("daily spin uses the exact weighted reward pools", () => {
  assert.deepEqual(DAILY_SPIN_POOLS.green.map(({ reward, weight }) => [reward, weight]), [
    [{ type: "xp", amount: 20 }, 4],
    [{ type: "xp", amount: 30 }, 2],
    [{ type: "xp", amount: 10 }, 2],
    [{ type: "xp", amount: 5 }, 2],
  ]);
  assert.deepEqual(DAILY_SPIN_POOLS.blue.map(({ reward, weight }) => [reward, weight]), [
    [{ type: "xp", amount: 50 }, 5],
    [{ type: "xp", amount: 70 }, 3],
    [{ type: "xp", amount: 100 }, 2],
  ]);
  assert.deepEqual(DAILY_SPIN_POOLS.gold.map(({ reward, weight }) => [reward, weight]), [
    [{ type: "characters", amount: 5000 }, 2],
    [{ type: "toll_free", days: 5 }, 1],
    [{ type: "xp_multiplier", multiplier: 5, hours: 24 }, 1],
  ]);
});

test("database reward configuration seeds every agreed outcome and weight", () => {
  const migration = readFileSync(
    new URL("../supabase/migrations/20261208000000_daily_spin.sql", import.meta.url),
    "utf8",
  );
  const expectedSeeds = [
    ["green", "xp_20", 20, 4], ["green", "xp_30", 30, 2],
    ["green", "xp_10", 10, 2], ["green", "xp_5", 5, 2],
    ["blue", "xp_50", 50, 5], ["blue", "xp_70", 70, 3],
    ["blue", "xp_100", 100, 2], ["gold", "characters_5000", 5000, 2],
    ["gold", "toll_free_5_days", 5, 1], ["gold", "xp_multiplier_5", 5, 1],
  ] as const;

  for (const [color, key, value, weight] of expectedSeeds) {
    assert.match(migration, new RegExp(`\\('${color}', '${key}', '[^']*', ${weight}\\)`));
    if (key.startsWith("xp_")) assert.match(migration, new RegExp(`"amount":${value}`));
    else if (key === "characters_5000") assert.match(migration, /"amount":5000/);
    else if (key === "toll_free_5_days") assert.match(migration, /"days":5/);
    else assert.match(migration, /"multiplier":5,"hours":24/);
  }
});

test("weighted reward draws honor every pool boundary", () => {
  for (const [color, pool] of Object.entries(DAILY_SPIN_POOLS)) {
    const total = pool.reduce((sum, item) => sum + item.weight, 0);
    assert.equal(total, color === "gold" ? 4 : 10);
    let lowerBound = 0;
    for (const item of pool) {
      const sample = (lowerBound + item.weight / 2) / total;
      assert.equal(weightedPick(pool, () => sample), item);
      lowerBound += item.weight;
    }
  }
});

test("daily challenge progression advances exactly one space and stops at 30", () => {
  assert.equal(advanceDailySpinPosition(0), 1);
  assert.equal(advanceDailySpinPosition(9), 10);
  assert.equal(advanceDailySpinPosition(29), 30);
  assert.equal(advanceDailySpinPosition(30), 30);
  assert.throws(() => advanceDailySpinPosition(-1));
  assert.throws(() => advanceDailySpinPosition(1.5));
});

test("only spaces 10, 20, and 30 award one ticket of the matching color", () => {
  assert.deepEqual(DAILY_SPIN_MILESTONES, [10, 20, 30]);
  assert.equal(milestoneColor(10), "green");
  assert.equal(milestoneColor(20), "blue");
  assert.equal(milestoneColor(30), "gold");
  assert.equal(milestoneColor(9), null);
  assert.equal(milestoneColor(11), null);
});
