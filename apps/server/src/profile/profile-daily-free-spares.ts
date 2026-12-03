import { ensureBlock, findBlock, setParam, type BlkBlock } from '@wto/blk';
import { intField } from './blk-fields.ts';

export const DAILY_FREE_SPARES = 5;
export const DAILY_FREE_SPARES_BLOCK = 'wtoDailyFreeSpares';

export interface BattleDailyFreeSpares {
  /** Freeze the UTC day and the allowance at battle launch, even across midnight. */
  readonly day: number;
  readonly limit: number;
}

export function dailyFreeSparesDay(nowMs = Date.now()): number {
  return Math.floor(nowMs / 86_400_000);
}

function dayBlock(profile: BlkBlock, day: number): BlkBlock | undefined {
  const ledger = findBlock(profile, DAILY_FREE_SPARES_BLOCK);
  return ledger && findBlock(ledger, String(day));
}

export function dailyFreeSparesLeft(profile: BlkBlock, day: number): number {
  let used = 0;
  for (const { value } of dayBlock(profile, day)?.params ?? []) {
    if (value.type === 'int' && value.value > 0) used += value.value;
  }
  return Math.max(0, DAILY_FREE_SPARES - used);
}

/** Both the live notification and the final report send the same cumulative total. */
export function recordDailyFreeSpares(
  profile: BlkBlock,
  session: { readonly sessionId: string; readonly dailyFreeSpares?: BattleDailyFreeSpares },
  total: number,
): boolean {
  const quota = session.dailyFreeSpares;
  if (!quota || !Number.isSafeInteger(total) || total < 1 || total > DAILY_FREE_SPARES) return false;
  const previous = intField(dayBlock(profile, quota.day), session.sessionId);
  const delta = Math.min(total - previous, quota.limit - previous, dailyFreeSparesLeft(profile, quota.day));
  if (delta <= 0) return false;
  const ledger = ensureBlock(profile, DAILY_FREE_SPARES_BLOCK);
  setParam(ensureBlock(ledger, String(quota.day)), session.sessionId, { type: 'int', value: previous + delta });
  return true;
}
