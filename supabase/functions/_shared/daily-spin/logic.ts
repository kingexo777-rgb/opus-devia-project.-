export type TicketColor = "green" | "blue" | "gold";
export type SpinReward = { type: "xp"; amount: number } | { type: "characters"; amount: 5000 } | { type: "toll_free"; days: 5 } | { type: "xp_multiplier"; multiplier: 5; hours: 24 };

export const DAILY_SPIN_SPACES = 30;
export const DAILY_SPIN_MILESTONES = [10, 20, 30] as const;

export const DAILY_SPIN_POOLS: Record<TicketColor, ReadonlyArray<{ reward: SpinReward; weight: number }>> = {
  green: [
    { reward: { type: "xp", amount: 20 }, weight: 4 },
    { reward: { type: "xp", amount: 30 }, weight: 2 },
    { reward: { type: "xp", amount: 10 }, weight: 2 },
    { reward: { type: "xp", amount: 5 }, weight: 2 },
  ],
  blue: [
    { reward: { type: "xp", amount: 50 }, weight: 5 },
    { reward: { type: "xp", amount: 70 }, weight: 3 },
    { reward: { type: "xp", amount: 100 }, weight: 2 },
  ],
  gold: [
    { reward: { type: "characters", amount: 5000 }, weight: 2 },
    { reward: { type: "toll_free", days: 5 }, weight: 1 },
    { reward: { type: "xp_multiplier", multiplier: 5, hours: 24 }, weight: 1 },
  ],
};

export function weightedPick<T extends { weight: number }>(
  pool: ReadonlyArray<T>,
  random: () => number = Math.random,
): T {
  if (pool.length === 0 || pool.some((item) => !Number.isFinite(item.weight) || item.weight <= 0)) {
    throw new Error("A weighted pool must contain positive weights");
  }
  const total = pool.reduce((sum, item) => sum + item.weight, 0);
  const draw = random();
  if (draw < 0 || draw >= 1) throw new Error("Random source must return a value in [0, 1)");
  let roll = draw * total;
  for (const item of pool) {
    if (roll < item.weight) return item;
    roll -= item.weight;
  }
  return pool[pool.length - 1];
}

export function advanceDailySpinPosition(position: number): number {
  if (!Number.isInteger(position) || position < 0 || position > DAILY_SPIN_SPACES) {
    throw new Error("Position must be an integer from 0 to 30");
  }
  return Math.min(position + 1, DAILY_SPIN_SPACES);
}

export function milestoneColor(position: number): TicketColor | null {
  if (position === 10) return "green";
  if (position === 20) return "blue";
  if (position === 30) return "gold";
  return null;
}
